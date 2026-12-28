codeunit 50213 "I2I E-Invoice Header Mgt."
{
    // Keeps the E-Invoice Header / Line / Error tables up to date.
    // Rules:
    //   - Input always comes from the posted document (via validator + JSON builder).
    //   - These tables are output only - they are never read back to build a payload.
    //   - The posted document's E-Invoice Status is the master status; the header copies it
    //     (table event subscribers below), so every existing status change is mirrored.
    Permissions = tabledata "Sales Invoice Header" = RM, tabledata "Sales Cr.Memo Header" = RM,
                  tabledata "I2I E-Invoice Header" = RIMD, tabledata "I2I E-Invoice Line" = RIMD,
                  tabledata "I2I E-Invoice Error" = RIMD;

    var
        Helper: Codeunit "I2I E-Inv. Data Helper";
        CannotRevalidateErr: Label '%1 %2 has status %3 and cannot be revalidated.', Comment = '%1 = document type, %2 = no., %3 = status';
        RevalidateOkMsg: Label '%1 %2 passed all checks and is Open for sending.', Comment = '%1 = document type, %2 = no.';
        RevalidateErrorsMsg: Label '%1 %2 could not be built. Open the E-Invoice to see the errors.', Comment = '%1 = document type, %2 = no.';
        SendRejectedQst: Label '%1 %2: E-Invoice status is now %3. ASP returned %4 error(s). Each error is listed on the E-Invoice, and the full response is in Log Entries.\\Do you want to open the E-Invoice now?', Comment = '%1 = document type, %2 = no., %3 = status, %4 = number of errors';
        StatusMsg: Label '%1 %2\\ASP status: %3\FTA (C5) response: %4\Buyer (C3) response: %5\Peppol status: %6', Comment = '%1 = document type, %2 = no., %3 = ASP status, %4 = C5 code, %5 = C3 code, %6 = Peppol status';
        StatusFailedMsg: Label '%1 %2\\ASP status: %3\\What is wrong: %4\\The errors are listed on the E-Invoice and the full response is in Log Entries.', Comment = '%1 = document type, %2 = no., %3 = state, %4 = failure reason';
        MlsRejectedTxt: Label '%1 rejected the e-invoice (response code %2).', Comment = '%1 = C3 buyer / C5 tax authority, %2 = response code';
        MlsErrorTxt: Label '%1: %2', Locked = true;
        PeppolFailedTxt: Label 'Peppol delivery failed.';
        EInvoiceTxt: Label 'E-Invoice';
        BuyerC3Txt: Label 'Buyer (C3)';
        AuthorityC5Txt: Label 'Tax authority (C5)';
        DeleteNotAllowedErr: Label '%1 %2 has status %3. Only documents that were not generated (Open, Rejected, Technical Error, Validation Error) can be deleted in ASP.', Comment = '%1 = document type, %2 = no., %3 = status';
        DeleteQst: Label 'Delete %1 %2 in ASP? This removes the saved document from the ASP E-Invoice module (not possible once it is generated).', Comment = '%1 = document type, %2 = no.';
        DeletedMsg: Label '%1 %2 was deleted in ASP.', Comment = '%1 = document type, %2 = no.';
        NotInASPMsg: Label '%1 %2 is not stored in ASP (it was never saved, for example because it failed validation), so there is nothing to delete. Use Reset to Open and send it again.', Comment = '%1 = document type, %2 = no.';
        DeleteFailedErr: Label '%1 %2 could not be deleted in ASP. %3', Comment = '%1 = document type, %2 = no., %3 = explanation';
        DetailFailedErr: Label 'The ASP detail of %1 %2 could not be read. %3', Comment = '%1 = document type, %2 = no., %3 = explanation';
        SendStatusMsg: Label '%1 %2: E-Invoice status is now %3.', Comment = '%1 = document type, %2 = no., %3 = status';
        SendResultMsg: Label '%1 %2: E-Invoice status is now %3.\\%4\\Use Log Entries for the full request and response.', Comment = '%1 = document type, %2 = no., %3 = status, %4 = log message';
        NoDocumentIdMsg: Label '%1 %2 has no ASP reference ID to check. Send it first.', Comment = '%1 = document type, %2 = no.';

    // ---------------------------------------------------------------------------------------
    // Revalidate: re-read the posted document, refresh header + lines, write BC errors.
    // ---------------------------------------------------------------------------------------

    procedure Revalidate(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; ShowResult: Boolean): Boolean
    var
        CurrentStatus: Enum "I2I E-Invoice Status";
        IsValid: Boolean;
    begin
        Helper.TestDocumentInScope(DocumentType, DocumentNo);
        CurrentStatus := GetPostedStatus(DocumentType, DocumentNo);
        if CurrentStatus in [CurrentStatus::"In Progress", CurrentStatus::Processed] then
            Error(CannotRevalidateErr, DocumentType, DocumentNo, CurrentStatus);

        IsValid := RefreshSnapshot(DocumentType, DocumentNo);
        if IsValid then
            SetPostedStatus(DocumentType, DocumentNo, CurrentStatus::Open)
        else
            SetPostedStatus(DocumentType, DocumentNo, CurrentStatus::"Validation Error");
        Commit();

        if ShowResult then
            ShowValidationSummary(DocumentType, DocumentNo, IsValid);
        exit(IsValid);
    end;

    // Valid: short confirmation. Errors: the Error Messages page, each row linked to the
    // record to fix. Errors that only ASP can report stay on the E-Invoice page.
    local procedure ShowValidationSummary(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; IsValid: Boolean)
    var
        ErrorDisplay: Codeunit "I2I E-Inv. Error Display";
        HasWarnings: Boolean;
    begin
        // Shows the Error Messages page when there are errors or optional warnings.
        if ErrorDisplay.CheckPostedDocument(DocumentType, DocumentNo, HasWarnings) then begin
            if IsValid and not HasWarnings then
                Message(RevalidateOkMsg, DocumentType, DocumentNo);
            if not IsValid then
                Message(RevalidateErrorsMsg, DocumentType, DocumentNo);
        end;
    end;

    // Rebuilds header + lines from the posted document and records BC check errors.
    // Returns true when there are no errors. Does not change the status.
    procedure RefreshSnapshot(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]): Boolean
    var
        EInvoiceHeader: Record "I2I E-Invoice Header";
        Validator: Codeunit "I2I E-Invoice Validator";
        Builder: Codeunit "I2I E-Inv. JSON Builder";
        Errors: List of [Text];
        ErrorLineNos: List of [Integer];
        WarningTexts: List of [Text];
        WarningLineNos: List of [Integer];
        WarningTableNos: List of [Integer];
        WarningSystemIds: List of [Guid];
        SourceLineNos: List of [Integer];
        JSONText: Text;
        Index: Integer;
        BCLineNo: Integer;
    begin
        GetOrCreateHeader(DocumentType, DocumentNo, EInvoiceHeader);
        FillFromPostedDocument(EInvoiceHeader);

        case DocumentType of
            DocumentType::Invoice:
                Validator.ValidateInvoice(DocumentNo, Errors);
            DocumentType::"Credit Memo":
                Validator.ValidateCreditMemo(DocumentNo, Errors);
        end;
        Validator.GetErrorLineNos(ErrorLineNos);
        Validator.GetWarnings(WarningTexts, WarningLineNos, WarningTableNos, WarningSystemIds);

        DeleteLinesAndErrors(EInvoiceHeader, true);
        if TryBuildPayload(Builder, DocumentType, DocumentNo, JSONText) then begin
            Builder.GetSourceLineNos(SourceLineNos);
            FillFromPayload(EInvoiceHeader, JSONText, SourceLineNos, Builder.GetModifiers());
        end else
            Errors.Add(GetLastErrorText());

        for Index := 1 to Errors.Count() do begin
            BCLineNo := 0;
            if Index <= ErrorLineNos.Count() then
                BCLineNo := ErrorLineNos.Get(Index);
            InsertError(EInvoiceHeader, FindLineBySourceLineNo(EInvoiceHeader."Entry No.", BCLineNo),
                Enum::"I2I E-Inv. Error Source"::"BC Check", '', '', Errors.Get(Index), false);
        end;
        for Index := 1 to WarningTexts.Count() do begin
            BCLineNo := 0;
            if Index <= WarningLineNos.Count() then
                BCLineNo := WarningLineNos.Get(Index);
            InsertError(EInvoiceHeader, FindLineBySourceLineNo(EInvoiceHeader."Entry No.", BCLineNo),
                Enum::"I2I E-Inv. Error Source"::"BC Check", '', '', WarningTexts.Get(Index), true);
        end;
        UpdateLineStatuses(EInvoiceHeader."Entry No.");

        EInvoiceHeader.Get(EInvoiceHeader."Entry No.");
        EInvoiceHeader."Last Validated At" := CurrentDateTime();
        EInvoiceHeader."Last Validated By" := CopyStr(UserId(), 1, MaxStrLen(EInvoiceHeader."Last Validated By"));
        EInvoiceHeader.Modify();
        exit(Errors.Count() = 0);
    end;

    [TryFunction]
    local procedure TryBuildPayload(var Builder: Codeunit "I2I E-Inv. JSON Builder"; DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; var JSONText: Text)
    begin
        JSONText := Builder.BuildUnchecked(DocumentNo, DocumentType);
    end;

    // ---------------------------------------------------------------------------------------
    // Results from ASP
    // ---------------------------------------------------------------------------------------

    // After Save + Generate. ASP errors replace earlier ones. DocumentId = the Generate referenceId.
    procedure RecordSubmission(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; RequestPayload: Text; ResponsePayload: Text; HTTPStatusCode: Integer; DocumentId: Text; MessageText: Text)
    var
        EInvoiceHeader: Record "I2I E-Invoice Header";
        Setup: Record "I2I E-Invoice Setup";
    begin
        GetOrCreateHeader(DocumentType, DocumentNo, EInvoiceHeader);
        if Setup.Get() then begin
            EInvoiceHeader.Environment := CopyStr(Helper.GetEnvironmentText(Setup), 1, MaxStrLen(EInvoiceHeader.Environment));
            EInvoiceHeader.Purpose := CopyStr(Setup."I2I Document Purpose Code", 1, MaxStrLen(EInvoiceHeader.Purpose));
            EInvoiceHeader.Source := CopyStr(Setup."I2I Base URL", 1, MaxStrLen(EInvoiceHeader.Source));
        end;
        EInvoiceHeader."Attempt Count" += 1;
        if EInvoiceHeader."First Sent At" = 0DT then
            EInvoiceHeader."First Sent At" := CurrentDateTime();
        EInvoiceHeader."Last Sent At" := CurrentDateTime();
        EInvoiceHeader."Last HTTP Status" := HTTPStatusCode;
        EInvoiceHeader."Last Message" := CopyStr(MessageText, 1, MaxStrLen(EInvoiceHeader."Last Message"));
        if DocumentId <> '' then begin
            EInvoiceHeader."Complyance Document ID" := CopyStr(DocumentId, 1, MaxStrLen(EInvoiceHeader."Complyance Document ID"));
            // New reference: the REPORT job starts again with the Generate E-Invoice Status API.
            EInvoiceHeader."Complyance State" := '';
        end;
        EInvoiceHeader."Final State" := '';
        EInvoiceHeader."Completed At" := 0DT;
        EInvoiceHeader.SetBlobText(EInvoiceHeader.FieldNo("Request JSON"), RequestPayload);
        EInvoiceHeader.SetBlobText(EInvoiceHeader.FieldNo("Response JSON"), ResponsePayload);
        EInvoiceHeader.Modify();

        DeleteComplyanceErrors(EInvoiceHeader."Entry No.");
        InsertComplyanceErrors(EInvoiceHeader, ResponsePayload);
        UpdateLineStatuses(EInvoiceHeader."Entry No.");
    end;

    // After the REPORT job reads a final result (accepted, failed or rejected).
    procedure RecordFinalState(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; State: Text; ResponsePayload: Text; MessageText: Text)
    var
        EInvoiceHeader: Record "I2I E-Invoice Header";
    begin
        GetOrCreateHeader(DocumentType, DocumentNo, EInvoiceHeader);
        EInvoiceHeader."Final State" := CopyStr(State, 1, MaxStrLen(EInvoiceHeader."Final State"));
        EInvoiceHeader."Completed At" := CurrentDateTime();
        EInvoiceHeader."Last HTTP Status" := 200;
        EInvoiceHeader."Last Message" := CopyStr(MessageText, 1, MaxStrLen(EInvoiceHeader."Last Message"));
        EInvoiceHeader.SetBlobText(EInvoiceHeader.FieldNo("Response JSON"), ResponsePayload);
        EInvoiceHeader.Modify();

        DeleteComplyanceErrors(EInvoiceHeader."Entry No.");
        InsertComplyanceErrors(EInvoiceHeader, ResponsePayload);
        UpdateLineStatuses(EInvoiceHeader."Entry No.");
    end;

    // Technical failure before ASP answered (timeout, 5xx, auth).
    procedure RecordTechnicalError(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; HTTPStatusCode: Integer; MessageText: Text)
    var
        EInvoiceHeader: Record "I2I E-Invoice Header";
    begin
        GetOrCreateHeader(DocumentType, DocumentNo, EInvoiceHeader);
        EInvoiceHeader."Last HTTP Status" := HTTPStatusCode;
        EInvoiceHeader."Last Message" := CopyStr(MessageText, 1, MaxStrLen(EInvoiceHeader."Last Message"));
        EInvoiceHeader.Modify();
    end;

    // ---------------------------------------------------------------------------------------
    // User actions
    // ---------------------------------------------------------------------------------------

    procedure SendNow(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20])
    var
        Sender: Codeunit "I2I E-Invoice Sender";
    begin
        if not Revalidate(DocumentType, DocumentNo, false) then begin
            ShowValidationSummary(DocumentType, DocumentNo, false);
            exit;
        end;
        Sender.SendDocument(DocumentType, DocumentNo);
        ShowSendResult(DocumentType, DocumentNo);
    end;

    // After Send Now. ASP errors are stored one per row on the E-Invoice (Errors part, mapped to lines)
    // and in the log entry, so the popup only summarises: a count and an offer to open the E-Invoice.
    // A technical failure has a single plain-language reason, which is shown directly.
    local procedure ShowSendResult(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20])
    var
        LogEntry: Record "I2I E-Invoice Log Entry";
        EInvoiceHeader: Record "I2I E-Invoice Header";
        Status: Enum "I2I E-Invoice Status";
        ErrorCount: Integer;
    begin
        if not GuiAllowed() then
            exit;
        Status := GetPostedStatus(DocumentType, DocumentNo);
        if FindHeader(DocumentType, DocumentNo, EInvoiceHeader) then begin
            EInvoiceHeader.CalcFields("No. of Errors");
            ErrorCount := EInvoiceHeader."No. of Errors";
        end;

        if ErrorCount > 0 then begin
            if Confirm(SendRejectedQst, true, DocumentType, DocumentNo, Status, ErrorCount) then
                OpenEInvoice(DocumentType, DocumentNo);
            exit;
        end;

        LogEntry.SetRange("I2I Document Type", DocumentType);
        LogEntry.SetRange("I2I Document No.", DocumentNo);
        if LogEntry.FindLast() then
            Message(SendResultMsg, DocumentType, DocumentNo, Status, LogEntry."I2I Message")
        else
            Message(SendStatusMsg, DocumentType, DocumentNo, Status);
    end;

    procedure CheckStatusNow(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20])
    var
        ReportJob: Codeunit "I2I E-Invoice Report Job";
        EInvoiceHeader: Record "I2I E-Invoice Header";
    begin
        if not ReportJob.CheckDocument(DocumentType, DocumentNo) then begin
            Message(NoDocumentIdMsg, DocumentType, DocumentNo);
            exit;
        end;
        if not GuiAllowed() then
            exit;
        if not FindHeader(DocumentType, DocumentNo, EInvoiceHeader) then
            exit;
        if EInvoiceHeader."Failure Reason" <> '' then
            Message(StatusFailedMsg, DocumentType, DocumentNo, EInvoiceHeader."Complyance State", EInvoiceHeader."Failure Reason")
        else
            Message(StatusMsg, DocumentType, DocumentNo, EInvoiceHeader."Complyance State", EInvoiceHeader."Government Response Code",
                EInvoiceHeader."Government Internal Status", EInvoiceHeader."Peppol Status");
    end;

    // Delete E-Invoice (POST /enriched/v0.1/eInvoice/delete): removes a saved, not generated document from ASP.
    procedure DeleteInASP(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20])
    var
        EInvoiceHeader: Record "I2I E-Invoice Header";
        APIClient: Codeunit "I2I E-Invoice API Client";
        JSONBuilder: Codeunit "I2I E-Inv. JSON Builder";
        CurrentStatus: Enum "I2I E-Invoice Status";
        ResponseText: Text;
        ResultMessage: Text;
        HTTPStatusCode: Integer;
        NotInASP: Boolean;
    begin
        CurrentStatus := GetPostedStatus(DocumentType, DocumentNo);
        if not (CurrentStatus in [CurrentStatus::Open, CurrentStatus::Rejected, CurrentStatus::Error, CurrentStatus::"Validation Error"]) then
            Error(DeleteNotAllowedErr, DocumentType, DocumentNo, CurrentStatus);
        if GuiAllowed() then
            if not Confirm(DeleteQst, false, DocumentType, DocumentNo) then
                exit;
        HTTPStatusCode := APIClient.DeleteEInvoice(JSONBuilder.BuildCriteriaJSON(DocumentType, DocumentNo), ResponseText);
        // VAL0288 "Document does not exists in system": ASP never stored it (e.g. it failed validation) - nothing to delete.
        NotInASP := StrPos(ResponseText, 'VAL0288') > 0;
        if ((HTTPStatusCode < 200) or (HTTPStatusCode >= 300)) and not NotInASP then
            Error(DeleteFailedErr, DocumentType, DocumentNo, APIClient.ExplainHttpFailure(HTTPStatusCode, ResponseText));
        if NotInASP then
            ResultMessage := StrSubstNo(NotInASPMsg, DocumentType, DocumentNo)
        else
            ResultMessage := StrSubstNo(DeletedMsg, DocumentType, DocumentNo);
        GetOrCreateHeader(DocumentType, DocumentNo, EInvoiceHeader);
        EInvoiceHeader."Last HTTP Status" := HTTPStatusCode;
        EInvoiceHeader."Last Message" := CopyStr(ResultMessage, 1, MaxStrLen(EInvoiceHeader."Last Message"));
        EInvoiceHeader."Complyance Document ID" := '';
        EInvoiceHeader."Complyance State" := '';
        EInvoiceHeader.Modify();
        Commit();
        if GuiAllowed() then
            Message('%1', ResultMessage);
    end;

    // E-Invoice Detail (POST /enriched/v0.1/eInvoice/detail): shows the document as ASP stores it.
    procedure ShowDetailFromASP(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20])
    var
        APIClient: Codeunit "I2I E-Invoice API Client";
        JSONBuilder: Codeunit "I2I E-Inv. JSON Builder";
        PayloadViewer: Page "I2I E-Invoice Payload Viewer";
        ResponseText: Text;
        HTTPStatusCode: Integer;
    begin
        HTTPStatusCode := APIClient.GetEInvoiceDetail(JSONBuilder.BuildCriteriaJSON(DocumentType, DocumentNo), ResponseText);
        if (HTTPStatusCode < 200) or (HTTPStatusCode >= 300) then
            Error(DetailFailedErr, DocumentType, DocumentNo, APIClient.ExplainHttpFailure(HTTPStatusCode, ResponseText));
        PayloadViewer.SetPayload(ResponseText);
        PayloadViewer.RunModal();
    end;

    // ---------------------------------------------------------------------------------------
    // Reading ASP status answers
    //   Reference status (Save Documents / Generate): { "requestType", "referenceId", "status": "YNS" | "IP" | "ER" |
    //   "P" | "PE", "errors": [...], "validationReport": [ { documentNumber, propertyErrors: [ { propertyName,
    //   errors } ] } ], "dataReport": [ { documentNumber, eInv: { errors }, peppol: {...} } ] } - DPW also answers
    //   P / PE / ER with HTTP 400. Documents carry peppol, peppolMls (C3) and taxAuthorityMls (C5); the E-Invoice
    //   Response sample names the MLS blocks C3Mls / C5Mls - both are read.
    // ---------------------------------------------------------------------------------------

    // Finds the ASP status and the document of DocumentNo in an answer. Returns false when the answer is unreadable.
    procedure ParseASPResult(ResponsePayload: Text; DocumentNo: Code[20]; var ASPStatus: Text; var DocumentObject: JsonObject; var HasDocument: Boolean): Boolean
    var
        Root: JsonObject;
        Documents: JsonArray;
    begin
        ASPStatus := '';
        HasDocument := false;
        Clear(DocumentObject);
        if Documents.ReadFrom(ResponsePayload) then begin
            ASPStatus := 'P';
            HasDocument := FindDocumentInArray(Documents, DocumentNo, DocumentObject);
            exit(true);
        end;
        if not Root.ReadFrom(ResponsePayload) then
            exit(false);
        ASPStatus := UpperCase(Txt(Root, 'status'));
        // A document with validation errors is reported in validationReport, processed ones in dataReport.
        if not TryGetDocument(Root, 'validationReport', DocumentNo, DocumentObject, HasDocument) then
            if not TryGetDocument(Root, 'dataReport', DocumentNo, DocumentObject, HasDocument) then
                if not TryGetDocument(Root, 'response', DocumentNo, DocumentObject, HasDocument) then
                    if not TryGetDocument(Root, 'responses', DocumentNo, DocumentObject, HasDocument) then
                        if not TryGetDocument(Root, 'result', DocumentNo, DocumentObject, HasDocument) then
                            if not TryGetDocument(Root, 'data', DocumentNo, DocumentObject, HasDocument) then
                                if not TryGetDocument(Root, 'documents', DocumentNo, DocumentObject, HasDocument) then
                                    if Txt(Root, 'documentNumber') <> '' then begin
                                        DocumentObject := Root;
                                        HasDocument := true;
                                    end;
        if ASPStatus = '' then
            if HasDocument then
                ASPStatus := 'P'
            else
                if HasArray(Root, 'errors') then
                    ASPStatus := 'ER';
        exit(ASPStatus <> '');
    end;

    // Decides the e-invoice status from an ASP answer. Returns true when the result is final.
    //   YNS / IP                          -> not final
    //   ER, or errors on the document     -> Rejected (ASP refused the document)
    //   Peppol Failed, C3 / C5 code RE    -> Failed
    //   C5 code AP / AB                   -> Accepted
    //   Peppol Delivered / EmailDelivered -> Accepted only with Setup "Accept on Peppol Delivery", else not final
    procedure EvaluateASPResult(ResponsePayload: Text; DocumentNo: Code[20]; var ASPStatus: Text; var NewStatus: Enum "I2I E-Invoice Status"; var StateText: Text): Boolean
    var
        Setup: Record "I2I E-Invoice Setup";
        DocumentObject: JsonObject;
        HasDocument: Boolean;
        PushStatus: Text;
        C3Code: Text;
        C5Code: Text;
    begin
        StateText := '';
        if not ParseASPResult(ResponsePayload, DocumentNo, ASPStatus, DocumentObject, HasDocument) then
            exit(false);
        StateText := ASPStatus;
        case ASPStatus of
            'YNS', 'IP':
                exit(false);
            'ER':
                begin
                    NewStatus := NewStatus::Rejected;
                    exit(true);
                end;
        end;
        if not HasDocument then
            exit(false); // P / PE without the document - check again (the E-Invoice Response API is used next time)

        if HasArray(DocumentObject, 'errors') or HasArray(DocumentObject, 'propertyErrors') then begin
            NewStatus := NewStatus::Rejected;
            StateText := ASPStatus + ' / ASP validation errors';
            exit(true);
        end;
        if HasArray(DocumentObject, 'eInv.errors') then begin
            NewStatus := NewStatus::Failed;
            StateText := ASPStatus + ' / e-invoice errors';
            exit(true);
        end;

        PushStatus := UpperCase(Txt(DocumentObject, 'peppol.pushStatus'));
        C3Code := UpperCase(Helper.TrimText(Txt2(DocumentObject, 'peppolMls.code', 'C3Mls.code')));
        C5Code := UpperCase(Helper.TrimText(Txt2(DocumentObject, 'taxAuthorityMls.code', 'C5Mls.code')));
        StateText := ASPStatus;
        if PushStatus <> '' then
            StateText += ' / Peppol ' + Txt(DocumentObject, 'peppol.pushStatus');
        if C3Code <> '' then
            StateText += ' / C3 ' + C3Code;
        if C5Code <> '' then
            StateText += ' / C5 ' + C5Code;

        if (PushStatus = 'FAILED') or IsRejectCode(C3Code) or IsRejectCode(C5Code) then begin
            NewStatus := NewStatus::Failed;
            exit(true);
        end;
        if C5Code in ['AP', 'AB', 'ACCEPTED'] then begin
            NewStatus := NewStatus::Processed;
            exit(true);
        end;
        if PushStatus in ['DELIVERED', 'EMAILDELIVERED'] then begin
            if not Setup.Get() then
                Clear(Setup);
            if Setup."I2I Accept on Peppol Delivery" then begin
                NewStatus := NewStatus::Processed;
                exit(true);
            end;
        end;
        exit(false);
    end;

    // First non-empty value of two paths (DPW uses different names in the status and the response APIs).
    local procedure Txt2(Source: JsonObject; Path1: Text; Path2: Text): Text
    var
        Value: Text;
    begin
        Value := Txt(Source, Path1);
        if Value = '' then
            Value := Txt(Source, Path2);
        exit(Value);
    end;

    local procedure IsRejectCode(MlsCode: Text): Boolean
    begin
        exit(MlsCode in ['RE', 'REJECTED', 'REJECT']);
    end;

    local procedure TryGetDocument(Root: JsonObject; PropertyName: Text; DocumentNo: Code[20]; var DocumentObject: JsonObject; var HasDocument: Boolean): Boolean
    var
        Token: JsonToken;
    begin
        if not Root.Get(PropertyName, Token) then
            exit(false);
        // An empty (or null) list is skipped, so the next list (e.g. dataReport after validationReport) is read.
        if Token.IsArray() then begin
            HasDocument := FindDocumentInArray(Token.AsArray(), DocumentNo, DocumentObject);
            exit(HasDocument);
        end;
        if Token.IsObject() then begin
            DocumentObject := Token.AsObject();
            HasDocument := true;
            exit(true);
        end;
        exit(false);
    end;

    // The document with this number; otherwise the first document of the array.
    local procedure FindDocumentInArray(Documents: JsonArray; DocumentNo: Code[20]; var DocumentObject: JsonObject): Boolean
    var
        Token: JsonToken;
        Found: Boolean;
    begin
        foreach Token in Documents do
            if Token.IsObject() then begin
                if not Found then begin
                    DocumentObject := Token.AsObject();
                    Found := true;
                end;
                if UpperCase(Txt(Token.AsObject(), 'documentNumber')) = UpperCase(DocumentNo) then begin
                    DocumentObject := Token.AsObject();
                    exit(true);
                end;
            end;
        exit(Found);
    end;

    local procedure HasArray(Source: JsonObject; Path: Text): Boolean
    var
        Token: JsonToken;
    begin
        if not Source.SelectToken(Path, Token) then
            exit(false);
        if not Token.IsArray() then
            exit(false);
        exit(Token.AsArray().Count() > 0);
    end;

    // Stores what a status check returned (Generate E-Invoice Status or E-Invoice Response): ASP status,
    // Peppol push status, C3 (buyer) and C5 (tax authority) MLS responses and - when something is wrong - the reason.
    // Called for every successful status check, also while the document is not final yet.
    procedure RecordStatusCheck(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; ResponsePayload: Text)
    var
        EInvoiceHeader: Record "I2I E-Invoice Header";
        Root: JsonObject;
        DocumentObject: JsonObject;
        Reasons: List of [Text];
        Paths: List of [Text];
        Reason: Text;
        FailureReason: Text;
        ASPStatus: Text;
        HasDocument: Boolean;
        Index: Integer;
        PathOffset: Integer;
    begin
        if not ParseASPResult(ResponsePayload, DocumentNo, ASPStatus, DocumentObject, HasDocument) then
            exit;

        GetOrCreateHeader(DocumentType, DocumentNo, EInvoiceHeader);
        EInvoiceHeader."Last Status Check At" := CurrentDateTime();
        EInvoiceHeader."Complyance State" := CopyStr(ASPStatus, 1, MaxStrLen(EInvoiceHeader."Complyance State"));
        if Root.ReadFrom(ResponsePayload) then
            CollectErrors(Root, 'errors', '', Reasons);
        if HasDocument then begin
            EInvoiceHeader."Peppol Status" := CopyStr(Txt(DocumentObject, 'peppol.pushStatus'), 1, MaxStrLen(EInvoiceHeader."Peppol Status"));
            EInvoiceHeader."Compliance UUID" := CopyStr(Txt(DocumentObject, 'peppol.documentUuid'), 1, MaxStrLen(EInvoiceHeader."Compliance UUID"));
            if EInvoiceHeader."Compliance UUID" = '' then
                EInvoiceHeader."Compliance UUID" := CopyStr(Txt(DocumentObject, 'eInv.uuid'), 1, MaxStrLen(EInvoiceHeader."Compliance UUID"));
            EInvoiceHeader."Government Status At" := ParseASPDateTime(Txt(DocumentObject, 'peppol.transmissionDate'));
            EInvoiceHeader."Government Response Code" := CopyStr(Helper.TrimText(Txt2(DocumentObject, 'taxAuthorityMls.code', 'C5Mls.code')), 1, MaxStrLen(EInvoiceHeader."Government Response Code"));
            EInvoiceHeader."Government Status" := CopyStr(Txt2(DocumentObject, 'taxAuthorityMls.pushStatus', 'C5Mls.description'), 1, MaxStrLen(EInvoiceHeader."Government Status"));
            EInvoiceHeader."Government Internal Status" := CopyStr(Helper.TrimText(Txt2(DocumentObject, 'peppolMls.code', 'C3Mls.code')), 1, MaxStrLen(EInvoiceHeader."Government Internal Status"));
            EInvoiceHeader."FTA Approval" := CopyStr(Txt2(DocumentObject, 'eInv.pushStatus', 'eInvoicePushStatus'), 1, MaxStrLen(EInvoiceHeader."FTA Approval"));
            EInvoiceHeader."Validation Result" := CopyStr(Txt(DocumentObject, 'documentStatus'), 1, MaxStrLen(EInvoiceHeader."Validation Result"));

            CollectErrors(DocumentObject, 'errors', '', Reasons);
            PathOffset := Reasons.Count();
            CollectPropertyErrors(DocumentObject, Reasons, Paths);
            CollectErrors(DocumentObject, 'eInv.errors', EInvoiceTxt, Reasons);
            CollectErrors(DocumentObject, 'peppol.errors', 'Peppol', Reasons);
            // MLS results: DPW reference status uses peppolMls (buyer C3) / taxAuthorityMls (FTA C5),
            // the E-Invoice Response sample C3Mls / C5Mls.
            CollectErrors(DocumentObject, 'peppolMls.errors', BuyerC3Txt, Reasons);
            CollectErrors(DocumentObject, 'C3Mls.errors', BuyerC3Txt, Reasons);
            CollectErrors(DocumentObject, 'taxAuthorityMls.errors', AuthorityC5Txt, Reasons);
            CollectErrors(DocumentObject, 'C5Mls.errors', AuthorityC5Txt, Reasons);
            if UpperCase(Txt(DocumentObject, 'peppol.pushStatus')) = 'FAILED' then
                if Reasons.Count() = 0 then
                    Reasons.Add(PeppolFailedTxt);
            if IsRejectCode(UpperCase(Helper.TrimText(Txt2(DocumentObject, 'peppolMls.code', 'C3Mls.code')))) then
                Reasons.Add(StrSubstNo(MlsRejectedTxt, BuyerC3Txt, Helper.TrimText(Txt2(DocumentObject, 'peppolMls.code', 'C3Mls.code'))));
            if IsRejectCode(UpperCase(Helper.TrimText(Txt2(DocumentObject, 'taxAuthorityMls.code', 'C5Mls.code')))) then
                Reasons.Add(StrSubstNo(MlsRejectedTxt, AuthorityC5Txt, Helper.TrimText(Txt2(DocumentObject, 'taxAuthorityMls.code', 'C5Mls.code'))));
        end;
        foreach Reason in Reasons do
            AppendReason(FailureReason, Reason);
        EInvoiceHeader."Failure Reason" := CopyStr(FailureReason, 1, MaxStrLen(EInvoiceHeader."Failure Reason"));
        EInvoiceHeader.SetBlobText(EInvoiceHeader.FieldNo("Response JSON"), ResponsePayload);
        EInvoiceHeader.Modify();

        // Every ASP, Peppol, C3 and C5 error as one row on the Errors part.
        // Property errors sit at positions PathOffset + 1 .. PathOffset + Paths.Count() in Reasons; their path
        // (e.g. items[0].taxRate) links them to the E-Invoice line.
        DeleteComplyanceErrors(EInvoiceHeader."Entry No.");
        Index := 0;
        foreach Reason in Reasons do begin
            Index += 1;
            if (Index > PathOffset) and (Index - PathOffset <= Paths.Count()) then
                InsertError(EInvoiceHeader, LineNoFromPath(Paths.Get(Index - PathOffset)), Enum::"I2I E-Inv. Error Source"::Complyance, Paths.Get(Index - PathOffset), '', Reason, false)
            else
                InsertError(EInvoiceHeader, 0, Enum::"I2I E-Inv. Error Source"::Complyance, '', '', Reason, false);
        end;
        UpdateLineStatuses(EInvoiceHeader."Entry No.");
    end;

    // validationReport[].propertyErrors: [ { "propertyName": "DocumentNumber", "errors": [ { "code", "message" } ] } ]
    // -> "DocumentNumber: VAL0001: Document Number must not be empty". Added first, with the property as path.
    local procedure CollectPropertyErrors(Source: JsonObject; var Reasons: List of [Text]; var Paths: List of [Text])
    var
        Token: JsonToken;
        PropertyToken: JsonToken;
        ErrorToken: JsonToken;
        PropertyObject: JsonObject;
        ErrorsToken: JsonToken;
        PropertyName: Text;
        Line: Text;
        CodeText: Text;
    begin
        if not Source.Get('propertyErrors', Token) then
            exit;
        if not Token.IsArray() then
            exit;
        foreach PropertyToken in Token.AsArray() do
            if PropertyToken.IsObject() then begin
                PropertyObject := PropertyToken.AsObject();
                PropertyName := Txt(PropertyObject, 'propertyName');
                if PropertyObject.Get('errors', ErrorsToken) then
                    if ErrorsToken.IsArray() then
                        foreach ErrorToken in ErrorsToken.AsArray() do
                            if ErrorToken.IsObject() then begin
                                CodeText := Helper.TrimText(Txt(ErrorToken.AsObject(), 'code'));
                                Line := Txt(ErrorToken.AsObject(), 'message');
                                if CodeText <> '' then
                                    Line := CodeText + ': ' + Line;
                                if PropertyName <> '' then
                                    Line := StrSubstNo(MlsErrorTxt, PropertyName, Line);
                                Reasons.Add(Line);
                                Paths.Add(PropertyName);
                            end;
            end;
    end;

    // errors: [ { "type", "code", "message" } ] or MLS errors: [ { "status", "description" } ] -> "Prefix: code: message".
    local procedure CollectErrors(Source: JsonObject; Path: Text; Prefix: Text; var Reasons: List of [Text])
    var
        Token: JsonToken;
        ItemToken: JsonToken;
        Item: JsonObject;
        Line: Text;
        CodeText: Text;
    begin
        if not Source.SelectToken(Path, Token) then
            exit;
        if not Token.IsArray() then
            exit;
        foreach ItemToken in Token.AsArray() do begin
            Line := '';
            if ItemToken.IsObject() then begin
                Item := ItemToken.AsObject();
                CodeText := Helper.TrimText(Txt(Item, 'code'));
                if CodeText = '' then
                    CodeText := Helper.TrimText(Txt(Item, 'status'));
                Line := Txt(Item, 'message');
                if Line = '' then
                    Line := Txt(Item, 'description');
                if CodeText <> '' then
                    Line := CodeText + ': ' + Line;
            end else
                if ItemToken.IsValue() then
                    if not ItemToken.AsValue().IsNull() then
                        Line := ItemToken.AsValue().AsText();
            if Line <> '' then begin
                if Prefix <> '' then
                    Line := StrSubstNo(MlsErrorTxt, Prefix, Line);
                Reasons.Add(Line);
            end;
        end;
    end;

    local procedure AppendReason(var Reason: Text; Line: Text)
    begin
        if Line = '' then
            exit;
        if Reason <> '' then
            Reason += '; ';
        Reason += Line;
    end;

    procedure ResetToOpen(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20])
    var
        LogMgt: Codeunit "I2I E-Invoice Log Mgt.";
        CurrentStatus: Enum "I2I E-Invoice Status";
    begin
        Helper.TestDocumentInScope(DocumentType, DocumentNo);
        CurrentStatus := GetPostedStatus(DocumentType, DocumentNo);
        if not (CurrentStatus in [CurrentStatus::Error, CurrentStatus::Failed, CurrentStatus::Validated,
                                  CurrentStatus::Rejected, CurrentStatus::"Validation Error"]) then
            exit;
        LogMgt.ResetDocumentForRetry(DocumentType, DocumentNo);
        SetPostedStatus(DocumentType, DocumentNo, CurrentStatus::Open);
        Commit();
    end;

    procedure OpenEInvoice(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20])
    var
        EInvoiceHeader: Record "I2I E-Invoice Header";
    begin
        if not FindHeader(DocumentType, DocumentNo, EInvoiceHeader) then begin
            RefreshSnapshot(DocumentType, DocumentNo);
            Commit();
            FindHeader(DocumentType, DocumentNo, EInvoiceHeader);
        end;
        Page.Run(Page::"I2I E-Invoice Document", EInvoiceHeader);
    end;

    procedure OpenPostedDocument(EInvoiceHeader: Record "I2I E-Invoice Header")
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        SalesCrMemoHeader: Record "Sales Cr.Memo Header";
    begin
        case EInvoiceHeader."Document Type" of
            EInvoiceHeader."Document Type"::Invoice:
                if SalesInvoiceHeader.Get(EInvoiceHeader."Document No.") then
                    Page.Run(Page::"Posted Sales Invoice", SalesInvoiceHeader);
            EInvoiceHeader."Document Type"::"Credit Memo":
                if SalesCrMemoHeader.Get(EInvoiceHeader."Document No.") then
                    Page.Run(Page::"Posted Sales Credit Memo", SalesCrMemoHeader);
        end;
    end;

    // ---------------------------------------------------------------------------------------
    // Status mirror: posted document status -> E-Invoice header status
    // ---------------------------------------------------------------------------------------

    [EventSubscriber(ObjectType::Table, Database::"Sales Invoice Header", 'OnAfterModifyEvent', '', false, false)]
    local procedure MirrorInvoiceStatus(var Rec: Record "Sales Invoice Header"; var xRec: Record "Sales Invoice Header"; RunTrigger: Boolean)
    begin
        if Rec.IsTemporary() then
            exit;
        SyncStatus(Enum::"Sales Document Type"::Invoice, Rec."No.", Rec."I2I E-Invoice Status");
    end;

    [EventSubscriber(ObjectType::Table, Database::"Sales Cr.Memo Header", 'OnAfterModifyEvent', '', false, false)]
    local procedure MirrorCreditMemoStatus(var Rec: Record "Sales Cr.Memo Header"; var xRec: Record "Sales Cr.Memo Header"; RunTrigger: Boolean)
    begin
        if Rec.IsTemporary() then
            exit;
        SyncStatus(Enum::"Sales Document Type"::"Credit Memo", Rec."No.", Rec."I2I E-Invoice Status");
    end;

    local procedure SyncStatus(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; NewStatus: Enum "I2I E-Invoice Status")
    var
        EInvoiceHeader: Record "I2I E-Invoice Header";
    begin
        if not FindHeader(DocumentType, DocumentNo, EInvoiceHeader) then begin
            if NewStatus = NewStatus::" " then
                exit;
            GetOrCreateHeader(DocumentType, DocumentNo, EInvoiceHeader);
            FillFromPostedDocument(EInvoiceHeader);
            EInvoiceHeader.Get(EInvoiceHeader."Entry No.");
        end;
        if EInvoiceHeader.Status = NewStatus then
            exit;
        EInvoiceHeader.Status := NewStatus;
        EInvoiceHeader.Modify();
    end;

    procedure GetPostedStatus(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]): Enum "I2I E-Invoice Status"
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        SalesCrMemoHeader: Record "Sales Cr.Memo Header";
    begin
        case DocumentType of
            DocumentType::Invoice:
                if SalesInvoiceHeader.Get(DocumentNo) then
                    exit(SalesInvoiceHeader."I2I E-Invoice Status");
            DocumentType::"Credit Memo":
                if SalesCrMemoHeader.Get(DocumentNo) then
                    exit(SalesCrMemoHeader."I2I E-Invoice Status");
        end;
        exit(Enum::"I2I E-Invoice Status"::" ");
    end;

    procedure SetPostedStatus(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; NewStatus: Enum "I2I E-Invoice Status")
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        SalesCrMemoHeader: Record "Sales Cr.Memo Header";
    begin
        case DocumentType of
            DocumentType::Invoice:
                if SalesInvoiceHeader.Get(DocumentNo) then begin
                    SalesInvoiceHeader."I2I E-Invoice Status" := NewStatus;
                    SalesInvoiceHeader.Modify();
                end;
            DocumentType::"Credit Memo":
                if SalesCrMemoHeader.Get(DocumentNo) then begin
                    SalesCrMemoHeader."I2I E-Invoice Status" := NewStatus;
                    SalesCrMemoHeader.Modify();
                end;
        end;
    end;

    // ---------------------------------------------------------------------------------------
    // Header / line filling
    // ---------------------------------------------------------------------------------------

    // All errors of the document as one text (for the activity log).
    procedure GetErrorSummary(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]): Text
    var
        EInvoiceHeader: Record "I2I E-Invoice Header";
        EInvoiceError: Record "I2I E-Invoice Error";
        Summary: Text;
    begin
        if not FindHeader(DocumentType, DocumentNo, EInvoiceHeader) then
            exit('');
        EInvoiceError.SetRange("Entry No.", EInvoiceHeader."Entry No.");
        EInvoiceError.SetRange(Severity, EInvoiceError.Severity::Error);
        if EInvoiceError.FindSet() then
            repeat
                if Summary <> '' then
                    Summary += '; ';
                if EInvoiceError."Line No." <> 0 then
                    Summary += StrSubstNo('Line %1: ', EInvoiceError."Line No.");
                Summary += EInvoiceError.Message;
            until EInvoiceError.Next() = 0;
        exit(Summary);
    end;

    procedure FindHeader(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; var EInvoiceHeader: Record "I2I E-Invoice Header"): Boolean
    begin
        EInvoiceHeader.Reset();
        EInvoiceHeader.SetCurrentKey("Document Type", "Document No.");
        EInvoiceHeader.SetRange("Document Type", DocumentType);
        EInvoiceHeader.SetRange("Document No.", DocumentNo);
        exit(EInvoiceHeader.FindFirst());
    end;

    local procedure GetOrCreateHeader(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; var EInvoiceHeader: Record "I2I E-Invoice Header")
    begin
        if FindHeader(DocumentType, DocumentNo, EInvoiceHeader) then begin
            EInvoiceHeader.Reset();
            exit;
        end;
        EInvoiceHeader.Reset();
        EInvoiceHeader.Init();
        EInvoiceHeader."Entry No." := 0;
        EInvoiceHeader."Document Type" := DocumentType;
        EInvoiceHeader."Document No." := DocumentNo;
        EInvoiceHeader.Status := GetPostedStatus(DocumentType, DocumentNo);
        EInvoiceHeader.Insert();
    end;

    // Basic values that are available even when the payload cannot be built.
    local procedure FillFromPostedDocument(var EInvoiceHeader: Record "I2I E-Invoice Header")
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        SalesCrMemoHeader: Record "Sales Cr.Memo Header";
    begin
        EInvoiceHeader.Get(EInvoiceHeader."Entry No.");
        case EInvoiceHeader."Document Type" of
            EInvoiceHeader."Document Type"::Invoice:
                if SalesInvoiceHeader.Get(EInvoiceHeader."Document No.") then begin
                    SalesInvoiceHeader.CalcFields(Amount, "Amount Including VAT");
                    EInvoiceHeader."Posting Date" := SalesInvoiceHeader."Posting Date";
                    EInvoiceHeader."Customer No." := SalesInvoiceHeader."Bill-to Customer No.";
                    EInvoiceHeader."Buyer Name" := CopyStr(SalesInvoiceHeader."Bill-to Name", 1, MaxStrLen(EInvoiceHeader."Buyer Name"));
                    EInvoiceHeader."Currency Code" := Helper.GetDocumentCurrencyISO(SalesInvoiceHeader."Currency Code");
                    EInvoiceHeader."Due Date" := SalesInvoiceHeader."Due Date";
                    EInvoiceHeader."Total Taxable Amount" := SalesInvoiceHeader.Amount;
                    EInvoiceHeader."Total VAT Amount" := SalesInvoiceHeader."Amount Including VAT" - SalesInvoiceHeader.Amount;
                    EInvoiceHeader."Total Incl. VAT" := SalesInvoiceHeader."Amount Including VAT";
                    EInvoiceHeader.Status := SalesInvoiceHeader."I2I E-Invoice Status";
                end;
            EInvoiceHeader."Document Type"::"Credit Memo":
                if SalesCrMemoHeader.Get(EInvoiceHeader."Document No.") then begin
                    SalesCrMemoHeader.CalcFields(Amount, "Amount Including VAT");
                    EInvoiceHeader."Posting Date" := SalesCrMemoHeader."Posting Date";
                    EInvoiceHeader."Customer No." := SalesCrMemoHeader."Bill-to Customer No.";
                    EInvoiceHeader."Buyer Name" := CopyStr(SalesCrMemoHeader."Bill-to Name", 1, MaxStrLen(EInvoiceHeader."Buyer Name"));
                    EInvoiceHeader."Currency Code" := Helper.GetDocumentCurrencyISO(SalesCrMemoHeader."Currency Code");
                    EInvoiceHeader."Original Invoice No." := SalesCrMemoHeader."Applies-to Doc. No.";
                    EInvoiceHeader."Total Taxable Amount" := SalesCrMemoHeader.Amount;
                    EInvoiceHeader."Total VAT Amount" := SalesCrMemoHeader."Amount Including VAT" - SalesCrMemoHeader.Amount;
                    EInvoiceHeader."Total Incl. VAT" := SalesCrMemoHeader."Amount Including VAT";
                    EInvoiceHeader.Status := SalesCrMemoHeader."I2I E-Invoice Status";
                end;
        end;
        EInvoiceHeader.Modify();
    end;

    // Header + lines exactly as they appear in the save payload that would be sent: { "data": [ { document } ] }.
    local procedure FillFromPayload(var EInvoiceHeader: Record "I2I E-Invoice Header"; JSONText: Text; SourceLineNos: List of [Integer]; Modifiers: Text)
    var
        Setup: Record "I2I E-Invoice Setup";
        Body: JsonObject;
        Documents: JsonArray;
        Payload: JsonObject;
        Token: JsonToken;
        LineToken: JsonToken;
        Lines: JsonArray;
        LineIndex: Integer;
        TotalTaxable: Decimal;
        TotalTax: Decimal;
    begin
        if not Body.ReadFrom(JSONText) then
            exit;
        if not Body.Get('data', Token) then
            exit;
        if not Token.IsArray() then
            exit;
        Documents := Token.AsArray();
        if not Documents.Get(0, Token) then
            exit;
        if not Token.IsObject() then
            exit;
        Payload := Token.AsObject();

        EInvoiceHeader.Get(EInvoiceHeader."Entry No.");
        if Setup.Get() then begin
            EInvoiceHeader.Environment := CopyStr(Helper.GetEnvironmentText(Setup), 1, MaxStrLen(EInvoiceHeader.Environment));
            EInvoiceHeader.Purpose := CopyStr(Setup."I2I Document Purpose Code", 1, MaxStrLen(EInvoiceHeader.Purpose));
            EInvoiceHeader.Source := CopyStr(Setup."I2I Base URL", 1, MaxStrLen(EInvoiceHeader.Source));
        end;

        // Invoice details
        EInvoiceHeader.UUID := CopyStr(Txt(Payload, 'documentUuid'), 1, MaxStrLen(EInvoiceHeader.UUID));
        EInvoiceHeader."Base Type" := CopyStr(Txt(Payload, 'documentType') + ' ' + Txt(Payload, 'documentTypePurpose'), 1, MaxStrLen(EInvoiceHeader."Base Type"));
        EInvoiceHeader.Modifiers := CopyStr(Modifiers, 1, MaxStrLen(EInvoiceHeader.Modifiers));
        EInvoiceHeader."Issue Date" := DT2Date(ParseASPDateTime(Txt(Payload, 'documentDate')));
        EInvoiceHeader."Due Date" := Dat(Payload, 'paymentDueDate');
        EInvoiceHeader."Currency Code" := CopyStr(Txt(Payload, 'documentCurrency'), 1, MaxStrLen(EInvoiceHeader."Currency Code"));
        EInvoiceHeader."Exchange Rate" := Dec(Payload, 'exchangeRate');
        if EInvoiceHeader."Exchange Rate" <> 0 then
            EInvoiceHeader."Tax Currency Code" := CopyStr(Helper.GetTaxCurrencyISO(), 1, MaxStrLen(EInvoiceHeader."Tax Currency Code"))
        else
            EInvoiceHeader."Tax Currency Code" := '';
        EInvoiceHeader."Original Invoice No." := CopyStr(Txt(Payload, 'documentReferenceDetails[0].referenceNumber'), 1, MaxStrLen(EInvoiceHeader."Original Invoice No."));
        EInvoiceHeader."Original Invoice Date" := DT2Date(ParseASPDateTime(Txt(Payload, 'documentReferenceDetails[0].referenceDate')));
        EInvoiceHeader."Credit Note Reason" := CopyStr(Txt(Payload, 'noteReason'), 1, MaxStrLen(EInvoiceHeader."Credit Note Reason"));
        EInvoiceHeader."Period Start Date" := Dat(Payload, 'documentPeriodStartDate');
        EInvoiceHeader."Period End Date" := Dat(Payload, 'documentPeriodEndDate');
        EInvoiceHeader."Billing Frequency" := CopyStr(Txt(Payload, 'documentFrequency'), 1, MaxStrLen(EInvoiceHeader."Billing Frequency"));
        EInvoiceHeader."Payment Means" := CopyStr(Txt(Payload, 'paymentDetails[0].paymentMode'), 1, MaxStrLen(EInvoiceHeader."Payment Means"));
        EInvoiceHeader."Payee IBAN" := CopyStr(Txt(Payload, 'paymentDetails[0].creditPaymentAccNumber'), 1, MaxStrLen(EInvoiceHeader."Payee IBAN"));
        EInvoiceHeader."Payment Terms" := CopyStr(Txt(Payload, 'paymentTermDetails[0].note'), 1, MaxStrLen(EInvoiceHeader."Payment Terms"));

        // Seller
        EInvoiceHeader."Seller Name" := CopyStr(Txt(Payload, 'billFromLegalName'), 1, MaxStrLen(EInvoiceHeader."Seller Name"));
        EInvoiceHeader."Seller TRN" := CopyStr(Txt(Payload, 'billFromTaxRegNo'), 1, MaxStrLen(EInvoiceHeader."Seller TRN"));
        SplitEndpoint(Txt(Payload, 'billFromEndpoint'), EInvoiceHeader."Seller Peppol Scheme", EInvoiceHeader."Seller Peppol ID");
        EInvoiceHeader."Seller Registration Type" := CopyStr(Txt(Payload, 'billFromLegalAgency[0].agencyID'), 1, MaxStrLen(EInvoiceHeader."Seller Registration Type"));
        EInvoiceHeader."Seller Registration No." := CopyStr(Txt(Payload, 'billFromLegalRegNo'), 1, MaxStrLen(EInvoiceHeader."Seller Registration No."));
        EInvoiceHeader."Seller Authority Name" := CopyStr(Txt(Payload, 'billFromLegalAgency[0].agencyName'), 1, MaxStrLen(EInvoiceHeader."Seller Authority Name"));
        EInvoiceHeader."Seller Address" := CopyStr(JoinAddress(Payload, 'billFrom'), 1, MaxStrLen(EInvoiceHeader."Seller Address"));
        EInvoiceHeader."Seller City" := CopyStr(Txt(Payload, 'billFromCity'), 1, MaxStrLen(EInvoiceHeader."Seller City"));
        EInvoiceHeader."Seller Emirate" := CopyStr(Txt(Payload, 'billFromCountrySubdivision'), 1, MaxStrLen(EInvoiceHeader."Seller Emirate"));
        EInvoiceHeader."Seller Country" := CopyStr(Txt(Payload, 'billFromCountry'), 1, MaxStrLen(EInvoiceHeader."Seller Country"));

        // Buyer
        EInvoiceHeader."Buyer Name" := CopyStr(Txt(Payload, 'billToLegalName'), 1, MaxStrLen(EInvoiceHeader."Buyer Name"));
        EInvoiceHeader."Buyer TRN" := CopyStr(Txt(Payload, 'billToTaxRegNo'), 1, MaxStrLen(EInvoiceHeader."Buyer TRN"));
        SplitEndpoint(Txt(Payload, 'billToEndpoint'), EInvoiceHeader."Buyer Peppol Scheme", EInvoiceHeader."Buyer Peppol ID");
        EInvoiceHeader."Buyer Registration Type" := CopyStr(Txt(Payload, 'billToLegalAgency[0].agencyID'), 1, MaxStrLen(EInvoiceHeader."Buyer Registration Type"));
        EInvoiceHeader."Buyer Registration No." := CopyStr(Txt(Payload, 'billToLegalRegNo'), 1, MaxStrLen(EInvoiceHeader."Buyer Registration No."));
        EInvoiceHeader."Buyer Authority Name" := CopyStr(Txt(Payload, 'billToLegalAgency[0].agencyName'), 1, MaxStrLen(EInvoiceHeader."Buyer Authority Name"));
        EInvoiceHeader."Buyer Address" := CopyStr(JoinAddress(Payload, 'billTo'), 1, MaxStrLen(EInvoiceHeader."Buyer Address"));
        EInvoiceHeader."Buyer City" := CopyStr(Txt(Payload, 'billToCity'), 1, MaxStrLen(EInvoiceHeader."Buyer City"));
        EInvoiceHeader."Buyer Emirate" := CopyStr(Txt(Payload, 'billToCountrySubdivision'), 1, MaxStrLen(EInvoiceHeader."Buyer Emirate"));
        EInvoiceHeader."Buyer Country" := CopyStr(Txt(Payload, 'billToCountry'), 1, MaxStrLen(EInvoiceHeader."Buyer Country"));
        EInvoiceHeader."Beneficiary ID" := CopyStr(Txt(Payload, 'billToIdentifier'), 1, MaxStrLen(EInvoiceHeader."Beneficiary ID"));

        // Lines (the save payload has no document-level taxable / VAT totals, so they are summed from the items)
        if Payload.Get('items', Token) then
            if Token.IsArray() then begin
                Lines := Token.AsArray();
                LineIndex := 0;
                foreach LineToken in Lines do begin
                    LineIndex += 1;
                    if LineToken.IsObject() then begin
                        InsertLine(EInvoiceHeader, LineIndex, LineToken.AsObject(), SourceLineNos);
                        TotalTaxable += Dec(LineToken.AsObject(), 'taxableAmount');
                        TotalTax += Dec(LineToken.AsObject(), 'taxAmount');
                    end;
                end;
            end;

        // Totals
        EInvoiceHeader."Total Taxable Amount" := TotalTaxable;
        EInvoiceHeader."Total VAT Amount" := TotalTax;
        EInvoiceHeader."Total Incl. VAT" := Dec(Payload, 'totalDocumentAmount');
        EInvoiceHeader."Amount Due" := Dec(Payload, 'paymentAmountDue');
        EInvoiceHeader."Total Incl. VAT (AED)" := Dec(Payload, 'totalDocAmountInAccCurrency');
        EInvoiceHeader."Total VAT (AED)" := Dec(Payload, 'totalTaxAmountInAccCurrency');
        EInvoiceHeader.Modify();
    end;

    // "0235:1234567890" -> scheme 0235, id 1234567890.
    local procedure SplitEndpoint(Endpoint: Text; var Scheme: Text[10]; var ParticipantID: Text[50])
    var
        Position: Integer;
    begin
        Scheme := '';
        ParticipantID := '';
        Position := StrPos(Endpoint, ':');
        if Position > 1 then begin
            Scheme := CopyStr(CopyStr(Endpoint, 1, Position - 1), 1, MaxStrLen(Scheme));
            ParticipantID := CopyStr(CopyStr(Endpoint, Position + 1), 1, MaxStrLen(ParticipantID));
        end else
            ParticipantID := CopyStr(Endpoint, 1, MaxStrLen(ParticipantID));
    end;

    // ASP dates: "yyyy-MM-dd hh:mm:ss" or "yyyy-MM-dd". Returns 0DT when the text cannot be read.
    procedure ParseASPDateTime(Value: Text): DateTime
    var
        DatePart: Date;
        TimePart: Time;
        Year: Integer;
        Month: Integer;
        Day: Integer;
        Hour: Integer;
        Minute: Integer;
        Second: Integer;
    begin
        Value := Helper.TrimText(Value);
        if StrLen(Value) < 10 then
            exit(0DT);
        if not Evaluate(Year, CopyStr(Value, 1, 4)) then
            exit(0DT);
        if not Evaluate(Month, CopyStr(Value, 6, 2)) then
            exit(0DT);
        if not Evaluate(Day, CopyStr(Value, 9, 2)) then
            exit(0DT);
        if (Year < 1753) or (Month < 1) or (Month > 12) or (Day < 1) or (Day > 31) then
            exit(0DT);
        DatePart := DMY2Date(Day, Month, Year);
        TimePart := 000000T;
        if StrLen(Value) >= 19 then
            if Evaluate(Hour, CopyStr(Value, 12, 2)) and Evaluate(Minute, CopyStr(Value, 15, 2)) and Evaluate(Second, CopyStr(Value, 18, 2)) then
                if (Hour < 24) and (Minute < 60) and (Second < 60) then
                    TimePart := 000000T + ((Hour * 3600 + Minute * 60 + Second) * 1000);
        exit(CreateDateTime(DatePart, TimePart));
    end;

    local procedure InsertLine(EInvoiceHeader: Record "I2I E-Invoice Header"; LineIndex: Integer; LineObject: JsonObject; SourceLineNos: List of [Integer])
    var
        EInvoiceLine: Record "I2I E-Invoice Line";
    begin
        EInvoiceLine.Init();
        EInvoiceLine."Entry No." := EInvoiceHeader."Entry No.";
        EInvoiceLine."Line No." := LineIndex;
        EInvoiceLine."Document Type" := EInvoiceHeader."Document Type";
        EInvoiceLine."Document No." := EInvoiceHeader."Document No.";
        if LineIndex <= SourceLineNos.Count() then
            EInvoiceLine."Source Line No." := SourceLineNos.Get(LineIndex);
        SetSourceTypeAndNo(EInvoiceLine);

        EInvoiceLine."Line ID" := CopyStr(Txt(LineObject, 'serialNumber'), 1, MaxStrLen(EInvoiceLine."Line ID"));
        EInvoiceLine.Name := CopyStr(Txt(LineObject, 'name'), 1, MaxStrLen(EInvoiceLine.Name));
        // seller item ID is sent as sellerIdentification
        EInvoiceLine.Description := CopyStr(Txt(LineObject, 'description'), 1, MaxStrLen(EInvoiceLine.Description));
        EInvoiceLine.Quantity := Dec(LineObject, 'invoicedQuantity');
        EInvoiceLine."Unit Code" := CopyStr(Txt(LineObject, 'invoicedQuantityUnitCode'), 1, MaxStrLen(EInvoiceLine."Unit Code"));
        EInvoiceLine."Net Price" := Dec(LineObject, 'netUnitPrice');
        EInvoiceLine."Gross Price" := Dec(LineObject, 'unitPrice');
        EInvoiceLine."Base Quantity" := Dec(LineObject, 'priceBaseQuantity');
        EInvoiceLine."Taxable Amount" := Dec(LineObject, 'taxableAmount');
        EInvoiceLine."Tax Category" := CopyStr(Txt(LineObject, 'taxCategoryCode'), 1, MaxStrLen(EInvoiceLine."Tax Category"));
        EInvoiceLine."Tax Rate" := Dec(LineObject, 'taxRate');
        EInvoiceLine."VAT Amount" := Dec(LineObject, 'taxAmount');
        EInvoiceLine."Line Total" := EInvoiceLine."Taxable Amount" + EInvoiceLine."VAT Amount";
        EInvoiceLine."Exemption Reason Code" := CopyStr(Txt(LineObject, 'taxExemptionReasonCode'), 1, MaxStrLen(EInvoiceLine."Exemption Reason Code"));
        if Txt(LineObject, 'isService') = 'N' then
            EInvoiceLine."Item Type" := 'Goods'
        else
            EInvoiceLine."Item Type" := 'Services';
        EInvoiceLine."SAC Code" := CopyStr(FindClassification(LineObject, false), 1, MaxStrLen(EInvoiceLine."SAC Code"));
        EInvoiceLine."HS Code" := CopyStr(FindClassification(LineObject, true), 1, MaxStrLen(EInvoiceLine."HS Code"));
        EInvoiceLine."VAT Amount (AED)" := Dec(LineObject, 'taxAmountInAccCurrency');
        if EInvoiceHeader."Exchange Rate" <> 0 then
            EInvoiceLine."Line Amount (AED)" := Round(EInvoiceLine."Taxable Amount" * EInvoiceHeader."Exchange Rate", 0.01)
        else
            EInvoiceLine."Line Amount (AED)" := EInvoiceLine."Taxable Amount";
        EInvoiceLine.Status := EInvoiceLine.Status::Valid;
        EInvoiceLine.Insert();
    end;

    // classificationCodeDetails[]: codeList HS = commodity code; any other list = SAC.
    local procedure FindClassification(LineObject: JsonObject; WantHS: Boolean): Text
    var
        Token: JsonToken;
        ItemToken: JsonToken;
        IsHS: Boolean;
    begin
        if not LineObject.Get('classificationCodeDetails', Token) then
            exit('');
        if not Token.IsArray() then
            exit('');
        foreach ItemToken in Token.AsArray() do
            if ItemToken.IsObject() then begin
                IsHS := UpperCase(Txt(ItemToken.AsObject(), 'codeList')) = 'HS';
                if IsHS = WantHS then
                    exit(Txt(ItemToken.AsObject(), 'classCode'));
            end;
        exit('');
    end;

    local procedure SetSourceTypeAndNo(var EInvoiceLine: Record "I2I E-Invoice Line")
    var
        SalesInvoiceLine: Record "Sales Invoice Line";
        SalesCrMemoLine: Record "Sales Cr.Memo Line";
    begin
        case EInvoiceLine."Document Type" of
            EInvoiceLine."Document Type"::Invoice:
                if SalesInvoiceLine.Get(EInvoiceLine."Document No.", EInvoiceLine."Source Line No.") then begin
                    EInvoiceLine.Type := SalesInvoiceLine.Type;
                    EInvoiceLine."No." := SalesInvoiceLine."No.";
                end;
            EInvoiceLine."Document Type"::"Credit Memo":
                if SalesCrMemoLine.Get(EInvoiceLine."Document No.", EInvoiceLine."Source Line No.") then begin
                    EInvoiceLine.Type := SalesCrMemoLine.Type;
                    EInvoiceLine."No." := SalesCrMemoLine."No.";
                end;
        end;
    end;

    // ---------------------------------------------------------------------------------------
    // Errors
    // ---------------------------------------------------------------------------------------

    // ASP returns "errors": [{ "type": "Error", "code": ..., "message": ... }] at the root or under "data".
    // When an error names a path such as documentItems[n] (zero-based), it is linked to E-Invoice line n + 1.
    local procedure InsertComplyanceErrors(EInvoiceHeader: Record "I2I E-Invoice Header"; ResponsePayload: Text)
    var
        Root: JsonObject;
        Token: JsonToken;
        ErrorToken: JsonToken;
        ErrorObject: JsonObject;
        GetsPath: Text;
        ErrorCode: Text;
        MessageText: Text;
    begin
        if ResponsePayload = '' then
            exit;
        if not Root.ReadFrom(ResponsePayload) then
            exit;
        if not Root.SelectToken('errors', Token) then
            if not Root.SelectToken('data.errors', Token) then
                exit;
        if not Token.IsArray() then
            exit;

        foreach ErrorToken in Token.AsArray() do begin
            GetsPath := '';
            ErrorCode := '';
            MessageText := '';
            if ErrorToken.IsObject() then begin
                ErrorObject := ErrorToken.AsObject();
                GetsPath := Txt(ErrorObject, 'path');
                if GetsPath = '' then
                    GetsPath := Txt(ErrorObject, 'field');
                ErrorCode := Txt(ErrorObject, 'code');
                MessageText := Txt(ErrorObject, 'message');
            end else
                if ErrorToken.IsValue() then
                    MessageText := ErrorToken.AsValue().AsText();
            if (MessageText <> '') or (GetsPath <> '') then
                InsertError(EInvoiceHeader, LineNoFromPath(GetsPath), Enum::"I2I E-Inv. Error Source"::Complyance, GetsPath, ErrorCode, MessageText, false);
        end;
    end;

    local procedure LineNoFromPath(GetsPath: Text): Integer
    var
        StartPos: Integer;
        EndPos: Integer;
        IndexText: Text;
        Index: Integer;
    begin
        // DPW paths: items[0].taxRate / Items[0].TaxRate (older layout: documentItems[0]...)
        StartPos := StrPos(LowerCase(GetsPath), 'items[');
        if StartPos = 0 then
            exit(0);
        IndexText := CopyStr(GetsPath, StartPos + StrLen('items['));
        EndPos := StrPos(IndexText, ']');
        if EndPos <= 1 then
            exit(0);
        if not Evaluate(Index, CopyStr(IndexText, 1, EndPos - 1)) then
            exit(0);
        exit(Index + 1);
    end;

    local procedure InsertError(EInvoiceHeader: Record "I2I E-Invoice Header"; LineNo: Integer; Source: Enum "I2I E-Inv. Error Source"; GetsPath: Text; ErrorCode: Text; MessageText: Text; IsWarning: Boolean)
    var
        EInvoiceError: Record "I2I E-Invoice Error";
        NextErrorNo: Integer;
    begin
        EInvoiceError.SetRange("Entry No.", EInvoiceHeader."Entry No.");
        if EInvoiceError.FindLast() then
            NextErrorNo := EInvoiceError."Error No." + 1
        else
            NextErrorNo := 1;

        EInvoiceError.Init();
        EInvoiceError."Entry No." := EInvoiceHeader."Entry No.";
        EInvoiceError."Error No." := NextErrorNo;
        EInvoiceError."Line No." := LineNo;
        EInvoiceError."Document Type" := EInvoiceHeader."Document Type";
        EInvoiceError."Document No." := EInvoiceHeader."Document No.";
        EInvoiceError.Source := Source;
        EInvoiceError."GETS Path" := CopyStr(GetsPath, 1, MaxStrLen(EInvoiceError."GETS Path"));
        EInvoiceError."Error Code" := CopyStr(ErrorCode, 1, MaxStrLen(EInvoiceError."Error Code"));
        EInvoiceError.Message := CopyStr(MessageText, 1, MaxStrLen(EInvoiceError.Message));
        EInvoiceError."Attempt No." := EInvoiceHeader."Attempt Count";
        EInvoiceError."Created At" := CurrentDateTime();
        if IsWarning then
            EInvoiceError.Severity := EInvoiceError.Severity::Warning
        else
            EInvoiceError.Severity := EInvoiceError.Severity::Error;
        EInvoiceError.Insert();
    end;

    local procedure FindLineBySourceLineNo(EntryNo: Integer; SourceLineNo: Integer): Integer
    var
        EInvoiceLine: Record "I2I E-Invoice Line";
    begin
        if SourceLineNo = 0 then
            exit(0);
        EInvoiceLine.SetCurrentKey("Entry No.", "Source Line No.");
        EInvoiceLine.SetRange("Entry No.", EntryNo);
        EInvoiceLine.SetRange("Source Line No.", SourceLineNo);
        if EInvoiceLine.FindFirst() then
            exit(EInvoiceLine."Line No.");
        exit(0);
    end;

    // Error when the line has at least one error, Warning when it only has warnings,
    // otherwise Valid. Error Message joins the messages (errors first).
    local procedure UpdateLineStatuses(EntryNo: Integer)
    var
        EInvoiceLine: Record "I2I E-Invoice Line";
        EInvoiceError: Record "I2I E-Invoice Error";
        MessageText: Text;
        HasError: Boolean;
        HasWarning: Boolean;
    begin
        EInvoiceLine.SetRange("Entry No.", EntryNo);
        if not EInvoiceLine.FindSet(true) then
            exit;
        repeat
            MessageText := '';
            HasError := false;
            HasWarning := false;
            EInvoiceError.SetRange("Entry No.", EntryNo);
            EInvoiceError.SetRange("Line No.", EInvoiceLine."Line No.");
            EInvoiceError.SetRange(Severity, EInvoiceError.Severity::Error);
            if EInvoiceError.FindSet() then
                repeat
                    HasError := true;
                    if MessageText <> '' then
                        MessageText += '; ';
                    MessageText += EInvoiceError.Message;
                until EInvoiceError.Next() = 0;
            EInvoiceError.SetRange(Severity, EInvoiceError.Severity::Warning);
            if EInvoiceError.FindSet() then
                repeat
                    HasWarning := true;
                    if MessageText <> '' then
                        MessageText += '; ';
                    MessageText += EInvoiceError.Message;
                until EInvoiceError.Next() = 0;
            EInvoiceError.SetRange(Severity);
            if HasError then
                EInvoiceLine.Status := EInvoiceLine.Status::Error
            else
                if HasWarning then
                    EInvoiceLine.Status := EInvoiceLine.Status::Warning
                else
                    EInvoiceLine.Status := EInvoiceLine.Status::Valid;
            EInvoiceLine."Error Message" := CopyStr(MessageText, 1, MaxStrLen(EInvoiceLine."Error Message"));
            EInvoiceLine.Modify();
        until EInvoiceLine.Next() = 0;
    end;

    local procedure DeleteLinesAndErrors(EInvoiceHeader: Record "I2I E-Invoice Header"; IncludeComplyanceErrors: Boolean)
    var
        EInvoiceLine: Record "I2I E-Invoice Line";
        EInvoiceError: Record "I2I E-Invoice Error";
    begin
        EInvoiceLine.SetRange("Entry No.", EInvoiceHeader."Entry No.");
        EInvoiceLine.DeleteAll();
        EInvoiceError.SetRange("Entry No.", EInvoiceHeader."Entry No.");
        if not IncludeComplyanceErrors then
            EInvoiceError.SetRange(Source, EInvoiceError.Source::"BC Check");
        EInvoiceError.DeleteAll();
    end;

    local procedure DeleteComplyanceErrors(EntryNo: Integer)
    var
        EInvoiceError: Record "I2I E-Invoice Error";
    begin
        EInvoiceError.SetRange("Entry No.", EntryNo);
        EInvoiceError.SetRange(Source, EInvoiceError.Source::Complyance);
        EInvoiceError.DeleteAll();
    end;

    // ---------------------------------------------------------------------------------------
    // JSON readers (path syntax: a.b[0].c)
    // ---------------------------------------------------------------------------------------

    local procedure Txt(Source: JsonObject; Path: Text): Text
    var
        Token: JsonToken;
    begin
        if not Source.SelectToken(Path, Token) then
            exit('');
        if not Token.IsValue() then
            exit('');
        if Token.AsValue().IsNull() then
            exit('');
        exit(Token.AsValue().AsText());
    end;

    local procedure Dec(Source: JsonObject; Path: Text): Decimal
    var
        Token: JsonToken;
    begin
        if not Source.SelectToken(Path, Token) then
            exit(0);
        if not Token.IsValue() then
            exit(0);
        if Token.AsValue().IsNull() then
            exit(0);
        exit(Token.AsValue().AsDecimal());
    end;

    local procedure Dat(Source: JsonObject; Path: Text): Date
    var
        Value: Date;
    begin
        if not Evaluate(Value, Txt(Source, Path), 9) then
            exit(0D);
        exit(Value);
    end;

    local procedure JoinAddress(Source: JsonObject; Path: Text): Text
    var
        Result: Text;
    begin
        // Path = billFrom / billTo: flat attributes billFromStreetName, billFromAdditionalStreetName
        Result := Txt(Source, Path + 'StreetName');
        if Txt(Source, Path + 'AdditionalStreetName') <> '' then
            Result += ', ' + Txt(Source, Path + 'AdditionalStreetName');
        exit(Result);
    end;
}
