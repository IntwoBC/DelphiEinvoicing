codeunit 50209 "I2I E-Invoice API Client"
{
    // ASP Tax Global E-Invoicing - enriched API (DPW Enriched API Specification - E-invoice, v1.0).
    // Authentication: "auth-token: <token>" header.
    //   With API Username + API Password on E-Invoice Setup, the token comes from
    //   POST /enriched/v0.1/authenticate/token (client-id / client-secret headers when set), is cached in
    //   Isolated Storage until shortly before it expires (~360 minutes - the API is limited to 100 calls/day
    //   sandbox, 50/day production) and is renewed once with forceRefresh when ASP answers 401 / AUTH0001.
    //   Without them, the manually entered Auth Token is used.
    //   Ping                     GET  /v0.1/ping   (no auth, 204 = up)
    //
    //   Save Documents           POST /enriched/v0.1/document/save        (confirmed by DPW; configurable, see Setup "Save Path")
    //   Generate E-Invoice       POST /enriched/v0.1/eInvoice/generate    -> { "referenceId" }   (async, optional callback-URL header)
    //   Generate E-Invoice Status GET /enriched/v0.1/reference/status?referenceId={referenceId}
    //   Delete E-Invoice         POST /enriched/v0.1/eInvoice/delete      -> 204 No Content
    //   E-Invoice Response       POST /enriched/v0.1/eInvoice/response
    //   E-Invoice Detail         POST /enriched/v0.1/eInvoice/detail
    //   E-Invoice Export         POST /enriched/v0.1/eInvoice/export

    procedure SendRequest(Method: Text; RelativePath: Text; RequestBody: Text; ExtraHeaders: Dictionary of [Text, Text]; var ResponseText: Text): Integer
    var
        Setup: Record "I2I E-Invoice Setup";
        AuthToken: Text;
        HTTPStatusCode: Integer;
    begin
        GetSetup(Setup);
        AddSetupHeaders(Setup, ExtraHeaders);
        AuthToken := GetAuthToken(Setup, false);
        HTTPStatusCode := SendWithAuthToken(BuildUri(Setup, RelativePath), Method, RequestBody, ExtraHeaders, AuthToken, GetTimeout(Setup), ResponseText);
        // Token expired or revoked: get a new one once and repeat the call.
        if Setup.UsesAuthenticateAPI() and (not NoTokenRenewal) and IsAuthFailure(HTTPStatusCode, ResponseText) then begin
            AuthToken := GetAuthToken(Setup, true);
            HTTPStatusCode := SendWithAuthToken(BuildUri(Setup, RelativePath), Method, RequestBody, ExtraHeaders, AuthToken, GetTimeout(Setup), ResponseText);
        end;
        exit(HTTPStatusCode);
    end;

    // The auth-token for the next call: cached token from the Authenticate API (new one when it is missing,
    // about to expire or ForceRefresh), or the manual Auth Token when no API Username / Password is set up.
    procedure GetAuthToken(var Setup: Record "I2I E-Invoice Setup"; ForceRefresh: Boolean): Text
    var
        Token: Text;
        ExpiryMinutes: Integer;
        ResponseText: Text;
        HTTPStatusCode: Integer;
    begin
        if not Setup.UsesAuthenticateAPI() then begin
            if not Setup.HasClientSecret() then
                Error(NoCredentialsErr);
            Token := Setup.GetClientSecret();
            if DelChr(Token, '<>', ' ') = '' then
                Error(NoCredentialsErr);
            exit(Token);
        end;

        if Setup.GetMissingAuthFields() <> '' then
            Error(MissingAuthFieldsErr, Setup.GetMissingAuthFields(), Setup."I2I Environment");

        if not ForceRefresh then
            if Setup.GetCachedToken(Token) then
                exit(Token);

        HTTPStatusCode := RequestToken(Setup, ForceRefresh, ResponseText);
        if not ReadToken(HTTPStatusCode, ResponseText, Token, ExpiryMinutes) then
            Error(TokenFailedErr, ExplainTokenFailure(HTTPStatusCode, ResponseText));
        Setup.SetCachedToken(Token, CurrentDateTime() + ExpiryMinutes * 60 * 1000);
        exit(Token);
    end;

    // POST /enriched/v0.1/authenticate/token  body { "forceRefresh", "username", "password" }
    // headers client-id / client-secret (all four values are required). Sends only; nothing is stored.
    local procedure RequestToken(var Setup: Record "I2I E-Invoice Setup"; ForceRefresh: Boolean; var ResponseText: Text): Integer
    var
        Client: HttpClient;
        HttpRequest: HttpRequestMessage;
        HttpResponse: HttpResponseMessage;
        RequestHeaders: HttpHeaders;
        RequestContent: HttpContent;
        ContentHeaders: HttpHeaders;
        Body: JsonObject;
        BodyText: Text;
        RequestUri: Text;
    begin
        Body.Add('forceRefresh', ForceRefresh);
        Body.Add('username', DelChr(Setup."I2I API Username", '<>', ' '));
        Body.Add('password', Setup.GetAPIPassword());
        Body.WriteTo(BodyText);

        RequestUri := BuildUri(Setup, GetTokenPath(Setup));
        Client.Timeout := GetTimeout(Setup);
        HttpRequest.Method := 'POST';
        HttpRequest.SetRequestUri(RequestUri);
        HttpRequest.GetHeaders(RequestHeaders);
        RequestHeaders.Add('Accept', 'application/json');
        RequestHeaders.TryAddWithoutValidation('User-Agent', UserAgentTxt);
        RequestHeaders.TryAddWithoutValidation('client-id', DelChr(Setup."I2I Client ID", '<>', ' '));
        RequestHeaders.TryAddWithoutValidation('client-secret', Setup.GetAPIClientSecret());

        RequestContent.WriteFrom(BodyText);
        RequestContent.GetHeaders(ContentHeaders);
        ContentHeaders.Clear();
        ContentHeaders.Add('Content-Type', 'application/json');
        HttpRequest.Content := RequestContent;

        if not Client.Send(HttpRequest, HttpResponse) then
            Error(ConnectionErr, RequestUri, GetLastErrorText());
        HttpResponse.Content.ReadAs(ResponseText);
        exit(HttpResponse.HttpStatusCode());
    end;

    // E-Invoice Setup "Token Path"; blank = /enriched/v0.1/authenticate/token.
    local procedure GetTokenPath(var Setup: Record "I2I E-Invoice Setup"): Text
    begin
        if DelChr(Setup."I2I Token Path", '<>', ' ') <> '' then
            exit(DelChr(Setup."I2I Token Path", '<>', ' '));
        exit(AuthenticatePathTxt);
    end;

    // { "token": "...", "expiryTimeInMinutes": 360 }
    local procedure ReadToken(HTTPStatusCode: Integer; ResponseText: Text; var Token: Text; var ExpiryMinutes: Integer): Boolean
    var
        ResponseJson: JsonObject;
        ValueToken: JsonToken;
    begin
        Token := '';
        ExpiryMinutes := 0;
        if (HTTPStatusCode < 200) or (HTTPStatusCode >= 300) then
            exit(false);
        if not ResponseJson.ReadFrom(ResponseText) then
            exit(false);
        if ResponseJson.Get('token', ValueToken) then
            if ValueToken.IsValue() then
                if not ValueToken.AsValue().IsNull() then
                    Token := ValueToken.AsValue().AsText();
        if ResponseJson.Get('expiryTimeInMinutes', ValueToken) then
            if ValueToken.IsValue() then
                if not ValueToken.AsValue().IsNull() then
                    ExpiryMinutes := ValueToken.AsValue().AsInteger();
        if (ExpiryMinutes <= 0) or (ExpiryMinutes > 1440) then
            ExpiryMinutes := 360;
        exit(Token <> '');
    end;

    local procedure ExplainTokenFailure(HTTPStatusCode: Integer; ResponseText: Text): Text
    var
        Errors: Text;
    begin
        Errors := ReadErrorList(ResponseText);
        if StrPos(Errors, 'VALD0005') > 0 then
            exit(StrSubstNo(WrongLoginTxt, Errors));
        exit(ExplainHttpFailure(HTTPStatusCode, ResponseText));
    end;

    // 401 / 403, or an AUTH error code (AUTH0001 = Access denied) in the answer.
    local procedure IsAuthFailure(HTTPStatusCode: Integer; ResponseText: Text): Boolean
    begin
        if HTTPStatusCode in [401, 403] then
            exit(true);
        if (HTTPStatusCode >= 200) and (HTTPStatusCode < 300) then
            exit(false);
        exit(StrPos(UpperCase(ReadErrorList(ResponseText)), 'AUTH0') > 0);
    end;

    // Saves the document (Detail-shaped payload) in ASP. The save API is not part of this specification:
    // confirm the path and body with ASP and set Save Path on E-Invoice Setup if it differs.
    procedure SaveDocument(RequestBody: Text; var ResponseText: Text): Integer
    var
        Setup: Record "I2I E-Invoice Setup";
        ExtraHeaders: Dictionary of [Text, Text];
        SavePath: Text;
    begin
        GetSetup(Setup);
        SavePath := DelChr(Setup."I2I Submit Path", '<>', ' ');
        if SavePath = '' then
            SavePath := SavePathTxt;
        exit(SendRequest('POST', SavePath, RequestBody, ExtraHeaders, ResponseText));
    end;

    // POST /enriched/v0.1/eInvoice/generate - body { "criterias": [ ... ] }, answer { "referenceId": "..." }.
    procedure GenerateEInvoice(CriteriaBody: Text; var ResponseText: Text): Integer
    var
        Setup: Record "I2I E-Invoice Setup";
        ExtraHeaders: Dictionary of [Text, Text];
    begin
        GetSetup(Setup);
        if DelChr(Setup."I2I Callback URL", '<>', ' ') <> '' then
            ExtraHeaders.Set('callback-URL', DelChr(Setup."I2I Callback URL", '<>', ' '));
        exit(SendRequest('POST', GeneratePathTxt, CriteriaBody, ExtraHeaders, ResponseText));
    end;

    // GET /enriched/v0.1/reference/status?referenceId={referenceId}
    procedure GetReferenceStatus(ReferenceId: Text; var ResponseText: Text): Integer
    var
        Setup: Record "I2I E-Invoice Setup";
        ExtraHeaders: Dictionary of [Text, Text];
        StatusPath: Text;
    begin
        GetSetup(Setup);
        StatusPath := DelChr(Setup."I2I Status Path", '<>', ' ');
        if StatusPath = '' then
            StatusPath := ReferenceStatusPathTxt;
        if StrPos(StatusPath, '%1') > 0 then
            StatusPath := StrSubstNo(StatusPath, ReferenceId)
        else
            StatusPath := StatusPath + ReferenceId;
        exit(SendRequest('GET', StatusPath, '', ExtraHeaders, ResponseText));
    end;

    // POST /enriched/v0.1/eInvoice/delete - only for documents not yet generated. Success = 204, no content.
    procedure DeleteEInvoice(CriteriaBody: Text; var ResponseText: Text): Integer
    var
        ExtraHeaders: Dictionary of [Text, Text];
    begin
        exit(SendRequest('POST', DeletePathTxt, CriteriaBody, ExtraHeaders, ResponseText));
    end;

    // POST /enriched/v0.1/eInvoice/response - current E-Invoice result (Peppol, C3 and C5 MLS) per document.
    procedure GetEInvoiceResponse(CriteriaBody: Text; var ResponseText: Text): Integer
    var
        ExtraHeaders: Dictionary of [Text, Text];
    begin
        exit(SendRequest('POST', ResponsePathTxt, CriteriaBody, ExtraHeaders, ResponseText));
    end;

    // POST /enriched/v0.1/eInvoice/detail - full document incl. items as stored in ASP.
    procedure GetEInvoiceDetail(CriteriaBody: Text; var ResponseText: Text): Integer
    var
        ExtraHeaders: Dictionary of [Text, Text];
    begin
        exit(SendRequest('POST', DetailPathTxt, CriteriaBody, ExtraHeaders, ResponseText));
    end;

    // POST /enriched/v0.1/eInvoice/export - filtered list of documents (paged with start / size).
    procedure ExportEInvoices(RequestBody: Text; var ResponseText: Text): Integer
    var
        ExtraHeaders: Dictionary of [Text, Text];
    begin
        exit(SendRequest('POST', ExportPathTxt, RequestBody, ExtraHeaders, ResponseText));
    end;

    // Test Connection (E-Invoice Setup). Nothing is created in ASP.
    //   1. Ping (GET /v0.1/ping, no auth)                  -> server reachable and up (204)
    //   2. Authenticate (only with API Username / Password)  -> credentials accepted, token cached
    //   3. Error Codes (GET /enriched/v0.1/error)            -> the token is accepted by the enriched APIs
    //      (read-only; a status check with a dummy reference ID makes the DPW sandbox answer 500 GEN0001)
    procedure TestConnection(var ResultText: Text): Boolean
    var
        Setup: Record "I2I E-Invoice Setup";
        ResponseText: Text;
        HTTPStatusCode: Integer;
        ApiMessage: Text;
        Token: Text;
        ExpiryMinutes: Integer;
        TestJson: JsonObject;
        TestArray: JsonArray;
        IsJson: Boolean;
        TokenLine: Text;
    begin
        GetSetup(Setup);
        if DelChr(Setup."I2I Base URL", '<>', ' ') = '' then begin
            ResultText := NoBaseUrlErr;
            exit(false);
        end;
        if (not Setup.UsesAuthenticateAPI()) and (not Setup.HasClientSecret()) then begin
            ResultText := NoCredentialsErr;
            exit(false);
        end;
        if Setup.UsesAuthenticateAPI() and (Setup.GetMissingAuthFields() <> '') then begin
            ResultText := StrSubstNo(MissingAuthFieldsErr, Setup.GetMissingAuthFields(), Setup."I2I Environment");
            exit(false);
        end;

        // 1. Ping
        ClearLastError();
        if not TryPing(Setup, HTTPStatusCode) then begin
            ResultText := StrSubstNo(TestNotReachedTxt, ExplainRuntimeError(GetLastErrorText()));
            exit(false);
        end;
        if (HTTPStatusCode < 200) or (HTTPStatusCode >= 300) then begin
            ResultText := StrSubstNo(PingFailedTxt, HTTPStatusCode, BuildUri(Setup, PingPathTxt));
            exit(false);
        end;

        // 2. Authenticate (forceRefresh = false: returns the current token while it is valid, so the daily limit is not used up)
        if Setup.UsesAuthenticateAPI() then begin
            ClearLastError();
            if not TryRequestToken(Setup, HTTPStatusCode, ResponseText) then begin
                ResultText := StrSubstNo(TestNotReachedTxt, ExplainRuntimeError(GetLastErrorText()));
                exit(false);
            end;
            if not ReadToken(HTTPStatusCode, ResponseText, Token, ExpiryMinutes) then begin
                ResultText := StrSubstNo(TokenFailedErr, StrSubstNo(CalledUrlTxt, BuildUri(Setup, GetTokenPath(Setup))) + ExplainTokenFailure(HTTPStatusCode, ResponseText));
                exit(false);
            end;
            Setup.SetCachedToken(Token, CurrentDateTime() + ExpiryMinutes * 60 * 1000);
            Commit();
            TokenLine := StrSubstNo(TokenOkTxt, Setup.GetTokenExpiresAt());
        end;

        // 3. Error Codes API with the token
        ClearLastError();
        NoTokenRenewal := true;
        if not TryGetErrorCodes(ResponseText, HTTPStatusCode) then begin
            NoTokenRenewal := false;
            ResultText := StrSubstNo(Step3FailedTxt, TokenLine, StrSubstNo(TestNotReachedTxt, ExplainRuntimeError(GetLastErrorText())));
            exit(false);
        end;
        NoTokenRenewal := false;

        ApiMessage := ReadApiMessage(ResponseText);
        IsJson := TestJson.ReadFrom(ResponseText) or TestArray.ReadFrom(ResponseText);
        if IsHtmlAnswer(ResponseText) then begin
            ResultText := StrSubstNo(Step3FailedTxt, TokenLine, StrSubstNo(TestHtmlTxt, HTTPStatusCode, BuildUri(Setup, ErrorCodesPathTxt)));
            exit(false);
        end;
        if IsAuthFailure(HTTPStatusCode, ResponseText) then begin
            ResultText := StrSubstNo(Step3FailedTxt, TokenLine, StrSubstNo(TestAuthFailedTxt, HTTPStatusCode, Setup."I2I Environment", ApiMessage));
            exit(false);
        end;
        if (HTTPStatusCode = 404) and not IsJson then begin
            ResultText := StrSubstNo(Step3FailedTxt, TokenLine, StrSubstNo(TestPathNotFoundTxt, HTTPStatusCode, BuildUri(Setup, ErrorCodesPathTxt)));
            exit(false);
        end;
        if (HTTPStatusCode < 200) or (HTTPStatusCode >= 300) then begin
            ResultText := StrSubstNo(Step3FailedTxt, TokenLine, StrSubstNo(CalledUrlTxt, BuildUri(Setup, ErrorCodesPathTxt)) + ExplainHttpFailure(HTTPStatusCode, ResponseText));
            exit(false);
        end;

        ResultText := StrSubstNo(TestOkTxt, Setup."I2I Environment", DelChr(Setup."I2I Base URL", '<>', ' ')) + TokenLine;
        exit(true);
    end;

    [TryFunction]
    local procedure TryPing(var Setup: Record "I2I E-Invoice Setup"; var HTTPStatusCode: Integer)
    var
        Client: HttpClient;
        HttpResponse: HttpResponseMessage;
        RequestUri: Text;
    begin
        RequestUri := BuildUri(Setup, PingPathTxt);
        Client.Timeout := GetTimeout(Setup);
        Client.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', UserAgentTxt);
        if not Client.Get(RequestUri, HttpResponse) then
            Error(ConnectionErr, RequestUri, GetLastErrorText());
        HTTPStatusCode := HttpResponse.HttpStatusCode();
    end;

    [TryFunction]
    local procedure TryRequestToken(var Setup: Record "I2I E-Invoice Setup"; var HTTPStatusCode: Integer; var ResponseText: Text)
    begin
        HTTPStatusCode := RequestToken(Setup, false, ResponseText);
    end;

    // GET /enriched/v0.1/error - list of the enriched API error codes (read-only).
    [TryFunction]
    local procedure TryGetErrorCodes(var ResponseText: Text; var HTTPStatusCode: Integer)
    var
        ExtraHeaders: Dictionary of [Text, Text];
    begin
        HTTPStatusCode := SendRequest('GET', ErrorCodesPathTxt, '', ExtraHeaders, ResponseText);
    end;

    local procedure SendWithAuthToken(RequestUri: Text; Method: Text; RequestBody: Text; ExtraHeaders: Dictionary of [Text, Text]; AuthToken: Text; TimeoutMs: Integer; var ResponseText: Text): Integer
    var
        Client: HttpClient;
        HttpRequest: HttpRequestMessage;
        HttpResponse: HttpResponseMessage;
        RequestHeaders: HttpHeaders;
        RequestContent: HttpContent;
        ContentHeaders: HttpHeaders;
        HeaderKey: Text;
        HeaderValue: Text;
    begin
        Client.Timeout := TimeoutMs;
        HttpRequest.Method := Method;
        HttpRequest.SetRequestUri(RequestUri);
        HttpRequest.GetHeaders(RequestHeaders);
        RequestHeaders.TryAddWithoutValidation('auth-token', AuthToken);
        RequestHeaders.Add('Accept', 'application/json');
        // Web firewalls in front of an API often refuse requests without a User-Agent (HTML 403).
        RequestHeaders.TryAddWithoutValidation('User-Agent', UserAgentTxt);

        foreach HeaderKey in ExtraHeaders.Keys() do begin
            ExtraHeaders.Get(HeaderKey, HeaderValue);
            if RequestHeaders.Contains(HeaderKey) then
                RequestHeaders.Remove(HeaderKey);
            RequestHeaders.TryAddWithoutValidation(HeaderKey, HeaderValue);
        end;

        if RequestBody <> '' then begin
            RequestContent.WriteFrom(RequestBody);
            RequestContent.GetHeaders(ContentHeaders);
            ContentHeaders.Clear();
            ContentHeaders.Add('Content-Type', 'application/json');
            HttpRequest.Content := RequestContent;
        end;

        if not Client.Send(HttpRequest, HttpResponse) then
            Error(ConnectionErr, RequestUri, GetLastErrorText());

        HttpResponse.Content.ReadAs(ResponseText);
        exit(HttpResponse.HttpStatusCode());
    end;

    // =====================================================================================
    // Plain-language explanations for technical failures (shown in the log and on the E-Invoice)
    // =====================================================================================

    // A runtime error raised while sending (no HTTP answer). Unknown errors are returned unchanged.
    procedure ExplainRuntimeError(ErrorText: Text): Text
    var
        Setup: Record "I2I E-Invoice Setup";
        LowerText: Text;
    begin
        LowerText := LowerCase(ErrorText);
        if LowerText.Contains('blocked') or LowerText.Contains('allowhttpclientrequests') or LowerText.Contains('httpclient request') then
            exit(StrSubstNo(BlockedExplainTxt, ErrorText));
        if LowerText.Contains('timed out') or LowerText.Contains('timeout') or LowerText.Contains('task was canceled') then begin
            if not Setup.Get() then
                Clear(Setup);
            exit(StrSubstNo(TimeoutExplainTxt, GetTimeout(Setup) div 1000, ErrorText));
        end;
        if LowerText.Contains('could not reach asp') then
            exit(StrSubstNo(ConnectionExplainTxt, ErrorText));
        exit(ErrorText);
    end;

    // An HTTP answer that is not a success.
    procedure ExplainHttpFailure(HTTPStatusCode: Integer; ResponseText: Text): Text
    var
        Setup: Record "I2I E-Invoice Setup";
        Explanation: Text;
        ApiMessage: Text;
    begin
        if not Setup.Get() then
            Clear(Setup);
        ApiMessage := ReadApiMessage(ResponseText);
        case true of
            HTTPStatusCode = 0:
                Explanation := StrSubstNo(NoResponseExplainTxt, HTTPStatusCode);
            HTTPStatusCode = 400:
                Explanation := StrSubstNo(BadRequestExplainTxt, HTTPStatusCode);
            HTTPStatusCode = 401:
                Explanation := StrSubstNo(UnauthorizedExplainTxt, HTTPStatusCode, Setup."I2I Environment");
            HTTPStatusCode = 403:
                if IsHtmlAnswer(ResponseText) then
                    Explanation := StrSubstNo(FirewallBlockedExplainTxt, HTTPStatusCode)
                else
                    Explanation := StrSubstNo(ForbiddenExplainTxt, HTTPStatusCode);
            HTTPStatusCode = 404:
                Explanation := StrSubstNo(NotFoundExplainTxt, HTTPStatusCode);
            HTTPStatusCode = 408:
                Explanation := StrSubstNo(TimeoutExplainTxt, GetTimeout(Setup) div 1000, '(HTTP 408)');
            HTTPStatusCode = 413:
                Explanation := StrSubstNo(TooLargeExplainTxt, HTTPStatusCode);
            HTTPStatusCode = 415:
                Explanation := StrSubstNo(ContentTypeExplainTxt, HTTPStatusCode);
            HTTPStatusCode = 429:
                Explanation := StrSubstNo(RateLimitExplainTxt, HTTPStatusCode);
            HTTPStatusCode >= 500:
                Explanation := StrSubstNo(ServerErrorExplainTxt, HTTPStatusCode);
            else
                Explanation := StrSubstNo(OtherStatusExplainTxt, HTTPStatusCode);
        end;
        if ApiMessage <> '' then
            Explanation += StrSubstNo(AspSaidTxt, ApiMessage);
        exit(Explanation);
    end;

    // ASP errors: { "errors": [ { "type": "Error", "code": "AUTH0001", "message": "Access Denied" } ] }
    // joined as "code: message; ...". Also reads a plain "message".
    // Also reads a bare list of property errors: [ { "propertyName", "errors": [ ... ] } ] (e.g. Delete -> 422).
    procedure ReadErrorList(ResponseText: Text): Text
    var
        ResponseJson: JsonObject;
        ResponseArray: JsonArray;
        Token: JsonToken;
    begin
        if ResponseArray.ReadFrom(ResponseText) then begin
            Token := ResponseArray.AsToken();
            exit(JoinErrors(Token));
        end;
        if not ResponseJson.ReadFrom(ResponseText) then
            exit('');
        if not ResponseJson.Get('errors', Token) then
            if not ResponseJson.Get('Errors', Token) then
                exit('');
        exit(JoinErrors(Token));
    end;

    // [ { "code", "message" } ] -> "code: message; ..."; property errors [ { "propertyName", "errors": [ ... ] } ]
    // -> "propertyName: code: message; ...". Key names are read in camelCase or PascalCase.
    procedure JoinErrors(ErrorsToken: JsonToken): Text
    var
        ErrorToken: JsonToken;
        NestedToken: JsonToken;
        ErrorObject: JsonObject;
        PropertyName: Text;
        Nested: Text;
        Line: Text;
        Result: Text;
        HasNested: Boolean;
    begin
        if not ErrorsToken.IsArray() then
            exit('');
        foreach ErrorToken in ErrorsToken.AsArray() do begin
            Line := '';
            if ErrorToken.IsObject() then begin
                ErrorObject := ErrorToken.AsObject();
                PropertyName := JsonText(ErrorObject, 'propertyName', 'PropertyName');
                HasNested := false;
                if PropertyName <> '' then
                    if ErrorObject.Get('errors', NestedToken) then
                        HasNested := true
                    else
                        HasNested := ErrorObject.Get('Errors', NestedToken);
                if HasNested then begin
                    Nested := JoinErrors(NestedToken);
                    Line := PropertyName + ': ' + Nested;
                end else begin
                    Line := JsonText(ErrorObject, 'code', 'Code');
                    if Line <> '' then
                        Line += ': ';
                    Line += JsonText(ErrorObject, 'message', 'Message');
                    Line += JsonText(ErrorObject, 'description', 'Description');
                end;
            end else
                if ErrorToken.IsValue() then
                    if not ErrorToken.AsValue().IsNull() then
                        Line := ErrorToken.AsValue().AsText();
            if Line <> '' then begin
                if Result <> '' then
                    Result += '; ';
                Result += Line;
            end;
        end;
        exit(Result);
    end;

    local procedure JsonText(Source: JsonObject; Name1: Text; Name2: Text): Text
    var
        ValueToken: JsonToken;
    begin
        if not Source.Get(Name1, ValueToken) then
            if not Source.Get(Name2, ValueToken) then
                exit('');
        if not ValueToken.IsValue() then
            exit('');
        if ValueToken.AsValue().IsNull() then
            exit('');
        exit(ValueToken.AsValue().AsText());
    end;

    local procedure IsHtmlAnswer(ResponseText: Text): Boolean
    begin
        exit(LowerCase(ResponseText).Contains('<html'));
    end;

    // "errors" or "message" from a JSON answer; a note when the answer is a web-server HTML page.
    local procedure ReadApiMessage(ResponseText: Text): Text
    var
        ResponseJson: JsonObject;
        Token: JsonToken;
        Result: Text;
    begin
        if ResponseText = '' then
            exit('');
        if IsHtmlAnswer(ResponseText) then
            exit(HtmlAnswerTxt);
        if not ResponseJson.ReadFrom(ResponseText) then
            exit(CopyStr(ResponseText, 1, 500));
        Result := ReadErrorList(ResponseText);
        if Result <> '' then
            exit(Result);
        if ResponseJson.Get('message', Token) then
            if Token.IsValue() then
                if not Token.AsValue().IsNull() then
                    Result := Token.AsValue().AsText();
        exit(Result);
    end;

    local procedure GetTimeout(Setup: Record "I2I E-Invoice Setup"): Integer
    begin
        if Setup."I2I Timeout (ms)" > 0 then
            exit(Setup."I2I Timeout (ms)");
        exit(60000);
    end;

    // Extra Headers: "name: value;name: value". Header names are lower-cased; auth-token cannot be overridden here.
    local procedure AddSetupHeaders(Setup: Record "I2I E-Invoice Setup"; var ExtraHeaders: Dictionary of [Text, Text])
    var
        Pairs: List of [Text];
        Pair: Text;
        HeaderName: Text;
        HeaderValue: Text;
        Position: Integer;
    begin
        if DelChr(Setup."I2I Extra Headers", '<>', ' ') = '' then
            exit;
        Pairs := Setup."I2I Extra Headers".Split(';');
        foreach Pair in Pairs do begin
            Position := StrPos(Pair, ':');
            if Position > 1 then begin
                HeaderName := LowerCase(DelChr(CopyStr(Pair, 1, Position - 1), '<>', ' '));
                HeaderValue := DelChr(CopyStr(Pair, Position + 1), '<>', ' ');
                if (HeaderName <> '') and (HeaderName <> 'auth-token') and (HeaderName <> 'content-type') then
                    if not ExtraHeaders.ContainsKey(HeaderName) then
                        ExtraHeaders.Set(HeaderName, HeaderValue);
            end;
        end;
    end;

    local procedure BuildUri(Setup: Record "I2I E-Invoice Setup"; RelativePath: Text): Text
    var
        BaseUrl: Text;
    begin
        BaseUrl := DelChr(Setup."I2I Base URL", '<>', ' ');
        if BaseUrl = '' then
            Error(NoBaseUrlErr);
        BaseUrl := DelChr(BaseUrl, '>', '/');
        if not RelativePath.StartsWith('/') then
            RelativePath := '/' + RelativePath;
        exit(BaseUrl + RelativePath);
    end;

    local procedure GetSetup(var Setup: Record "I2I E-Invoice Setup")
    begin
        if not Setup.Get() then
            Error(SetupMissingMsg);
    end;

    var
        NoTokenRenewal: Boolean;
        ConnectionErr: Label 'Business Central could not reach ASP at %1. %2', Comment = '%1 = URL, %2 = runtime error';
        NoCredentialsErr: Label 'No ASP login is set up for this environment. On E-Invoice Setup enter API Username, API Password, Client ID and Client Secret (the token is then renewed automatically), or paste an Auth Token.';
        MissingAuthFieldsErr: Label 'To get the auth-token, E-Invoice Setup needs API Username, API Password, Client ID and Client Secret for environment %2. Missing: %1.', Comment = '%1 = missing field names, %2 = environment';
        TokenFailedErr: Label 'Business Central could not get an auth-token from ASP. %1', Comment = '%1 = explanation';
        WrongLoginTxt: Label 'DPW did not accept the login (%1). Check API Username, API Password, Client ID and Client Secret on E-Invoice Setup for the selected environment.', Comment = '%1 = ASP error';
        TokenOkTxt: Label ' The auth-token is valid until %1 and is renewed automatically.', Comment = '%1 = date/time';
        PingFailedTxt: Label 'The ASP server answered the health check with HTTP %1 (%2) instead of 204. Check the Base URL, or ASP may be down.', Comment = '%1 = HTTP status, %2 = URL';
        AuthenticatePathTxt: Label '/enriched/v0.1/authenticate/token', Locked = true;
        PingPathTxt: Label '/v0.1/ping', Locked = true;
        NoBaseUrlErr: Label 'Base URL is empty. Open E-Invoice Setup and enter the ASP Tax Global E-Invoicing base URL for this environment (scheme and host only, without /enriched/...).';
        BlockedExplainTxt: Label 'Business Central blocked the call to ASP. Sandbox environments block outgoing calls from extensions by default: open Extension Management, select the e-invoicing extension, choose Configure and turn on Allow HttpClient Requests. Details: %1', Comment = '%1 = runtime error';
        TimeoutExplainTxt: Label 'ASP did not answer within %1 seconds. Try again later, or raise Timeout (ms) on E-Invoice Setup. %2', Comment = '%1 = seconds, %2 = details';
        ConnectionExplainTxt: Label '%1 Check Base URL on E-Invoice Setup (scheme and host only) and the internet connection of the environment.', Comment = '%1 = runtime error';
        NoResponseExplainTxt: Label 'No answer was received from ASP (HTTP %1). The document is retried automatically.', Comment = '%1 = HTTP status';
        BadRequestExplainTxt: Label 'ASP could not read the request (HTTP %1). Check the document data, Save Path and Extra Headers on E-Invoice Setup.', Comment = '%1 = HTTP status';
        UnauthorizedExplainTxt: Label 'The login was not accepted (HTTP %1). Check API Username / API Password (or the Auth Token) on E-Invoice Setup for environment %2.', Comment = '%1 = HTTP status, %2 = environment';
        FirewallBlockedExplainTxt: Label 'The web firewall in front of ASP refused the request before it reached the API (HTTP %1). Compare with a request that works in Postman (headers, Base URL); if it still fails, send the Response JSON from Log Entries to ASP support.', Comment = '%1 = HTTP status';
        UserAgentTxt: Label 'BC-EInvoicing/1.0', Locked = true;
        ForbiddenExplainTxt: Label 'ASP refused access (HTTP %1). Check that the auth-token is allowed to use the enriched E-Invoice APIs for this entity.', Comment = '%1 = HTTP status';
        NotFoundExplainTxt: Label 'The ASP address was not found (HTTP %1). Check Base URL, Save Path and Generate Status Path on E-Invoice Setup (clear the paths to use the defaults).', Comment = '%1 = HTTP status';
        TooLargeExplainTxt: Label 'The document is too large for ASP (HTTP %1).', Comment = '%1 = HTTP status';
        ContentTypeExplainTxt: Label 'ASP did not accept the content type (HTTP %1).', Comment = '%1 = HTTP status';
        RateLimitExplainTxt: Label 'ASP is limiting the number of calls (HTTP %1). The document is retried automatically.', Comment = '%1 = HTTP status';
        ServerErrorExplainTxt: Label 'ASP had a problem on its side (HTTP %1). The document is retried automatically; if it keeps failing, contact ASP support.', Comment = '%1 = HTTP status';
        OtherStatusExplainTxt: Label 'ASP answered with HTTP status %1.', Comment = '%1 = HTTP status';
        AspSaidTxt: Label ' ASP said: %1', Comment = '%1 = message from ASP';
        HtmlAnswerTxt: Label 'the web server answered with an HTML error page, so the request did not reach the API';
        SetupMissingMsg: Label 'E-invoice setup has not been configured.';
        SavePathTxt: Label '/enriched/v0.1/document/save', Locked = true;
        GeneratePathTxt: Label '/enriched/v0.1/eInvoice/generate', Locked = true;
        ReferenceStatusPathTxt: Label '/enriched/v0.1/reference/status?referenceId=%1', Locked = true;
        DeletePathTxt: Label '/enriched/v0.1/eInvoice/delete', Locked = true;
        ResponsePathTxt: Label '/enriched/v0.1/eInvoice/response', Locked = true;
        DetailPathTxt: Label '/enriched/v0.1/eInvoice/detail', Locked = true;
        ExportPathTxt: Label '/enriched/v0.1/eInvoice/export', Locked = true;
        ErrorCodesPathTxt: Label '/enriched/v0.1/error', Locked = true;
        TestOkTxt: Label 'Connection OK (%1, %2): 1) Ping OK, 2) login OK, 3) the e-invoice APIs accepted the auth-token.', Comment = '%1 = environment, %2 = base URL';
        Step3FailedTxt: Label 'Steps 1-2 OK (server reachable, login accepted).%1 Step 3 (e-invoice API check) failed: %2', Comment = '%1 = token line, %2 = explanation';
        CalledUrlTxt: Label 'Called %1. ', Comment = '%1 = URL';
        TestNotReachedTxt: Label 'ASP could not be reached. %1', Comment = '%1 = explanation';
        TestHtmlTxt: Label 'The server answered with a web page instead of the API (HTTP %1) at %2. Check the Base URL (scheme and host only, without /enriched/...) or ask ASP whether a firewall blocks Business Central.', Comment = '%1 = HTTP status, %2 = URL';
        TestAuthFailedTxt: Label 'ASP was reached, but the auth-token was not accepted by the e-invoice APIs (HTTP %1, environment %2). Ask DPW to check that the API user may use the enriched APIs for this entity. %3', Comment = '%1 = HTTP status, %2 = environment, %3 = ASP message';
        TestPathNotFoundTxt: Label 'The server was reached, but the API path was not found (HTTP %1) at %2. Check the Base URL and the Generate Status Path.', Comment = '%1 = HTTP status, %2 = URL';
}
