table 50203 "I2I E-Invoice Setup"
{
    Caption = 'E-Invoice Setup';
    DataClassification = ToBeClassified;

    fields
    {
        field(1; "I2I Primary Key"; Code[20])
        {
            Caption = 'Primary Key';
            DataClassification = ToBeClassified;
        }
        field(2; "I2I Environment"; Enum "I2I E-Invoice Environment")
        {
            Caption = 'Environment';

            trigger OnValidate()
            begin
                if ("I2I Environment" = "I2I Environment"::PROD) and ("I2I Test Start Date" <> 0D) then
                    Error(TestPeriodInProdErr);
                TestGoLiveDate();
            end;
        }
        field(3; "I2I Base URL"; Text[250])
        {
            Caption = 'Base URL';
        }
        field(4; "I2I Client ID"; Text[100])
        {
            Caption = 'Client ID';
            ToolTip = 'Specifies the client-id from DPW. Required, together with Client Secret, API Username and API Password, to get the auth-token.';
        }
        // field(5; "I2I Client Secret"; Text[250])
        // {
        //     Caption = 'I2I Client Secret';
        // }
        field(5; "I2I Token Expires At"; DateTime)
        {
            Caption = 'Token Expires At';
        }
        field(6; "I2I Max Technical Retries"; Integer)
        {
            InitValue = 3;
            Caption = 'Max Technical Retries';
        }
        field(7; "I2I Go-Live Date"; Date)
        {
            Caption = 'Go-Live Date';
            ToolTip = 'Specifies the first posting date that is e-invoiced in PROD. Documents posted before it are never validated or sent in PROD. In STAGE / UAT it is ignored, so it never blocks testing.';

            trigger OnValidate()
            begin
                TestGoLiveDate();
            end;
        }
        // Complyance only - not used by the ASP enriched API.
        field(9; "I2I Purpose"; Option)
        {
            Caption = 'Purpose';
            OptionMembers = invoicing,validate;
            OptionCaption = 'invoicing (send and report),validate (test only - nothing is stored)';
        }
        field(10; "I2I Source"; Text[50])
        {
            Caption = 'Source (name:version)';
            Description = 'Fallback only - Source Name and Source Version take precedence.';
        }
        // ---------- Connection ----------
        field(11; "I2I Enabled"; Boolean)
        {
            Caption = 'Enabled';

            trigger OnValidate()
            begin
                TestGoLiveDate();
            end;
        }
        // ASP Tax Global (DPW) enriched API. Blank paths use the defaults from the API specification.
        field(12; "I2I Submit Path"; Text[250])
        {
            Caption = 'Save Path';
            ToolTip = 'Specifies the path of the API that saves the document in ASP before E-Invoice generation. Blank = /enriched/v0.1/document/save.';
        }
        field(13; "I2I Status Path"; Text[250])
        {
            Caption = 'Generate Status Path';
            ToolTip = 'Specifies the path of the Generate E-Invoice Status API. %1 is replaced by the reference ID. Blank = /enriched/v0.1/reference/status?referenceId=%1.';
        }
        field(14; "I2I Extra Headers"; Text[250])
        {
            Caption = 'Extra Headers';
        }
        field(15; "I2I Timeout (ms)"; Integer)
        {
            Caption = 'Timeout (ms)';
            InitValue = 60000;
            MinValue = 0;
        }
        field(16; "I2I API Header"; Text[100])
        {
            Caption = 'API Header';
        }
        // ---------- Request values ----------
        field(20; "I2I Source Name"; Text[50])
        {
            Caption = 'Source Name';
        }
        field(21; "I2I Source Version"; Text[20])
        {
            Caption = 'Source Version';
        }
        field(22; "I2I Validation Purpose"; Option)
        {
            Caption = 'Validation Purpose';
            OptionMembers = validate,invoicing;
            OptionCaption = 'validate,invoicing';
        }
        field(25; "I2I Submit to Government"; Boolean)
        {
            Caption = 'Submit to Government';
        }
        field(26; "I2I ASP"; Enum "I2I E-Invoice ASP")
        {
            Caption = 'ASP';
        }
        field(27; "I2I Get URL"; Text[250])
        {
            Caption = 'Get URL';
        }
        field(28; "I2I Default Unit Code"; Code[10])
        {
            Caption = 'Default Unit Code (UN/ECE)';
            ToolTip = 'Specifies the UN/ECE Recommendation 20 unit code (IBT-130) sent for lines whose unit of measure has no International Standard Code, or that have no unit of measure (for example G/L Account lines). C62 = one / unit.';
        }
        // Off (default, also for the existing setup record): BC saves the document in ASP, then calls Generate.
        field(30; "I2I Skip Save"; Boolean)
        {
            Caption = 'Skip Save (generate only)';
            ToolTip = 'Specifies that Business Central only calls Generate E-Invoice, because another process already saves the documents in ASP. When off, Business Central calls Save Documents, which also generates the e-invoice (Auto Push Or Generate).';
        }
        field(32; "I2I Callback URL"; Text[250])
        {
            Caption = 'Callback URL';
            ToolTip = 'Specifies the URL sent in the callback-URL header of Generate E-Invoice. ASP posts the generate status to this URL; it must be whitelisted in the ASP environment. Leave blank to rely on the REPORT job only.';
        }
        field(33; "I2I Entity TIN"; Text[10])
        {
            Caption = 'Entity TIN';
            ToolTip = 'Specifies the entity TIN (10 characters) registered in ASP. Blank = the first 10 digits of the TRN on Company Information.';
        }
        // Off (default): a document is Accepted only when the tax authority (C5 MLS) accepted it.
        field(34; "I2I Accept on Peppol Delivery"; Boolean)
        {
            Caption = 'Accept on Peppol Delivery';
            ToolTip = 'Specifies that a document is Accepted as soon as Peppol reports Delivered, without waiting for the tax authority (C5 MLS) response. When off, the REPORT job keeps checking until the C5 response arrives.';
        }
        field(35; "I2I Transaction Type"; Code[10])
        {
            Caption = 'Transaction Type';
            ToolTip = 'Specifies the ASP transactionType sent in the save payload. Blank = NOR (normal).';
        }
        field(36; "I2I Document Purpose Code"; Code[20])
        {
            Caption = 'Document Purpose Code';
            ToolTip = 'The save payload always sends PEDEL for this value. Stored legacy values are ignored.';
        }
        // DPW Authenticate API (POST /enriched/v0.1/authenticate/token). The API password and client secret
        // are kept in Isolated Storage per environment; the token (valid ~360 minutes) is cached there too.
        field(37; "I2I API Username"; Text[100])
        {
            Caption = 'API Username';
            ToolTip = 'Specifies the API username from DPW. With API Username and API Password filled, Business Central gets and renews the auth-token itself.';

            trigger OnValidate()
            begin
                ClearCachedToken();
            end;
        }
        field(38; "I2I Token Path"; Text[250])
        {
            Caption = 'Token Path';
            ToolTip = 'Specifies the path of the Authenticate API that returns the auth-token. Blank = /enriched/v0.1/authenticate/token.';

            trigger OnValidate()
            begin
                ClearCachedToken();
            end;
        }
        field(39; "I2I Auto Push Or Generate"; Code[20])
        {
            Caption = 'Auto Push Or Generate';
            ToolTip = 'The save payload always sends PEDEL for this value. Stored legacy values are ignored.';
        }
        field(31; "I2I Test Start Date"; Date)
        {
            Caption = 'Test Start Date';
            ToolTip = 'Optional, STAGE / UAT only: the first posting date that is e-invoiced while testing. Blank = every posting date. The Go-Live Date does not apply outside PROD.';

            trigger OnValidate()
            begin
                if ("I2I Test Start Date" <> 0D) and ("I2I Environment" = "I2I Environment"::PROD) then
                    Error(TestPeriodInProdErr);
            end;
        }
        field(29; "I2I Nest Payload"; Boolean)
        {
            Caption = 'Nest Payload (not used)';
            ToolTip = 'Not used by the ASP enriched API (was a Complyance mapping option).';
        }
    }
    keys
    {
        key(PK; "I2I Primary Key")
        {
            Clustered = true;
        }
    }
    procedure SetClientSecret(NewSecret: Text)
    begin
        if NewSecret = '' then begin
            if IsolatedStorage.Contains(SecretKey(), DataScope::Company) then
                IsolatedStorage.Delete(SecretKey(), DataScope::Company);
            exit;
        end;
        IsolatedStorage.Set(SecretKey(), NewSecret, DataScope::Company);
    end;

    procedure HasClientSecret(): Boolean
    begin
        exit(IsolatedStorage.Contains(SecretKey(), DataScope::Company));
    end;

    // ---------- Scope: which posting dates are e-invoiced ----------
    //   PROD          : from the Go-Live Date on (blank Go-Live Date = nothing is sent).
    //   STAGE / UAT   : the Go-Live Date is ignored - from the Test Start Date on, or every date when it is blank.

    // First posting date that is e-invoiced. 0D outside PROD = no limit; 0D in PROD = nothing in scope.
    procedure GetScopeStartDate(): Date
    begin
        if IsTestEnvironment() then
            exit("I2I Test Start Date");
        exit("I2I Go-Live Date");
    end;

    procedure IsPostingDateInScope(PostingDate: Date): Boolean
    begin
        if IsTestEnvironment() then
            exit(PostingDate >= "I2I Test Start Date");    // 0D = every date
        if "I2I Go-Live Date" = 0D then
            exit(false);
        exit(PostingDate >= "I2I Go-Live Date");
    end;

    // True when something can be sent at all (PROD needs a Go-Live Date; STAGE / UAT always can).
    procedure IsScopeConfigured(): Boolean
    begin
        if IsTestEnvironment() then
            exit(true);
        exit("I2I Go-Live Date" <> 0D);
    end;

    procedure IsTestEnvironment(): Boolean
    begin
        exit("I2I Environment" <> "I2I Environment"::PROD);
    end;

    // Kept for callers: a Test Start Date limits the dates only outside PROD.
    procedure IsTestingPeriodActive(): Boolean
    begin
        exit(IsTestEnvironment() and ("I2I Test Start Date" <> 0D));
    end;

    local procedure TestGoLiveDate()
    begin
        if "I2I Enabled" and not IsScopeConfigured() then
            Error(GoLiveRequiredErr);
    end;

    // ---------- Authenticate API credentials (per environment) ----------

    procedure SetAPIPassword(NewValue: Text)
    begin
        SetSecret(APIPasswordKey(), NewValue);
        ClearCachedToken();
    end;

    procedure HasAPIPassword(): Boolean
    begin
        exit(IsolatedStorage.Contains(APIPasswordKey(), DataScope::Company));
    end;

    procedure GetAPIPassword(): Text
    begin
        exit(GetSecret(APIPasswordKey()));
    end;

    procedure SetAPIClientSecret(NewValue: Text)
    begin
        SetSecret(APIClientSecretKey(), NewValue);
        ClearCachedToken();
    end;

    procedure HasAPIClientSecret(): Boolean
    begin
        exit(IsolatedStorage.Contains(APIClientSecretKey(), DataScope::Company));
    end;

    procedure GetAPIClientSecret(): Text
    begin
        exit(GetSecret(APIClientSecretKey()));
    end;

    // True when any of the four Authenticate API values is filled: Business Central then gets the token itself
    // and all four are required (see GetMissingAuthFields). False = only a manual Auth Token is used.
    procedure UsesAuthenticateAPI(): Boolean
    begin
        exit((DelChr("I2I API Username", '<>', ' ') <> '') or HasAPIPassword() or
             (DelChr("I2I Client ID", '<>', ' ') <> '') or HasAPIClientSecret());
    end;

    // Names of the Authenticate API values that are still empty, e.g. 'Client ID, Client Secret'. '' = complete.
    procedure GetMissingAuthFields(): Text
    var
        Missing: Text;
    begin
        if DelChr("I2I API Username", '<>', ' ') = '' then
            AddMissing(Missing, FieldCaption("I2I API Username"));
        if not HasAPIPassword() then
            AddMissing(Missing, APIPasswordCaptionTxt);
        if DelChr("I2I Client ID", '<>', ' ') = '' then
            AddMissing(Missing, FieldCaption("I2I Client ID"));
        if not HasAPIClientSecret() then
            AddMissing(Missing, ClientSecretCaptionTxt);
        exit(Missing);
    end;

    local procedure AddMissing(var Missing: Text; FieldName: Text)
    begin
        if Missing <> '' then
            Missing += ', ';
        Missing += FieldName;
    end;

    // The token from the Authenticate API is stored where a manual Auth Token is stored, with its expiry.
    procedure SetCachedToken(Token: Text; ExpiresAt: DateTime)
    begin
        SetClientSecret(Token);
        SetSecret(TokenExpiryKey(), Format(ExpiresAt, 0, 9));
    end;

    // Returns the cached token when it is still valid for at least 5 minutes.
    procedure GetCachedToken(var Token: Text): Boolean
    var
        ExpiresAt: DateTime;
    begin
        Token := '';
        ExpiresAt := GetTokenExpiresAt();
        if ExpiresAt = 0DT then
            exit(false);
        if ExpiresAt < CurrentDateTime() + 5 * 60 * 1000 then
            exit(false);
        Token := GetSecret(SecretKey());
        exit(Token <> '');
    end;

    procedure GetTokenExpiresAt(): DateTime
    var
        ExpiresAt: DateTime;
    begin
        if not Evaluate(ExpiresAt, GetSecret(TokenExpiryKey()), 9) then
            exit(0DT);
        exit(ExpiresAt);
    end;

    // Forces a new token on the next call (credentials or environment changed).
    procedure ClearCachedToken()
    begin
        SetSecret(TokenExpiryKey(), '');
    end;

    local procedure SetSecret(StorageKey: Text; NewValue: Text)
    begin
        if NewValue = '' then begin
            if IsolatedStorage.Contains(StorageKey, DataScope::Company) then
                IsolatedStorage.Delete(StorageKey, DataScope::Company);
            exit;
        end;
        IsolatedStorage.Set(StorageKey, NewValue, DataScope::Company);
    end;

    local procedure GetSecret(StorageKey: Text): Text
    var
        Value: Text;
    begin
        if not IsolatedStorage.Get(StorageKey, DataScope::Company, Value) then
            exit('');
        exit(Value);
    end;

    local procedure APIPasswordKey(): Text
    begin
        exit('I2IEInvApiPassword-' + Format("I2I Environment"));
    end;

    local procedure APIClientSecretKey(): Text
    begin
        exit('I2IEInvApiClientSecret-' + Format("I2I Environment"));
    end;

    local procedure TokenExpiryKey(): Text
    begin
        exit('I2IEInvTokenExpiry-' + Format("I2I Environment"));
    end;

    procedure GetClientSecret(): Text
    var
        Value: Text;
    begin
        if not IsolatedStorage.Get(SecretKey(), DataScope::Company, Value) then
            Error(MissingSecretErr);
        exit(Value);
    end;

    local procedure SecretKey(): Text
    begin
        exit('I2IEInvClientSecret-' + Format("I2I Environment"));
    end;

    var
        GoLiveRequiredErr: Label 'In PROD, set the Go-Live Date before you enable e-invoicing. Only documents posted on or after that date are e-invoiced. (In STAGE / UAT no Go-Live Date is needed.)';
        TestPeriodInProdErr: Label 'A testing period cannot be used when Environment is PROD. Clear the Test Start Date first; in production only the Go-Live Date applies.';
        APIPasswordCaptionTxt: Label 'API Password';
        ClientSecretCaptionTxt: Label 'Client Secret';
        MissingSecretErr: Label 'The ASP auth-token is not set up for this environment (E-Invoice Setup > Auth Token).';
}
