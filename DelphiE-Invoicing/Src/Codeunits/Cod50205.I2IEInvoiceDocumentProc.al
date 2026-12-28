codeunit 50205 "I2I E-Invoice Doc. Processor"
{
    TableNo = "I2I E-Invoice Log Entry";
    Permissions = tabledata "Sales Invoice Header" = RM, tabledata "Sales Cr.Memo Header" = RM, tabledata "I2I E-Invoice Log Entry" = R;

    trigger OnRun()
    begin
        case Rec."I2I Document Type" of
            Enum::"Sales Document Type"::Invoice:
                ProcessInvoice(Rec."I2I Entry No.", Rec."I2I Document No.", Rec."I2I Client Transmission ID");
            Enum::"Sales Document Type"::"Credit Memo":
                ProcessCreditMemo(Rec."I2I Entry No.", Rec."I2I Document No.", Rec."I2I Client Transmission ID");
            else
                Error('Unsupported e-invoice document type %1.', Rec."I2I Document Type");
        end;
    end;

    local procedure ProcessInvoice(EntryNo: Integer; DocumentNo: Code[20]; ClientTransmissionID: Text[100])
    var
        HeaderMgt: Codeunit "I2I E-Invoice Header Mgt.";
        LogMgt: Codeunit "I2I E-Invoice Log Mgt.";
        JSONText: Text;
    begin
        // Refresh the E-Invoice header/lines from the posted document and run the BC checks.
        if not HeaderMgt.RefreshSnapshot(Enum::"Sales Document Type"::Invoice, DocumentNo) then begin
            SetDocumentStatus(Enum::"Sales Document Type"::Invoice, DocumentNo, Enum::"I2I E-Invoice Status"::"Validation Error");
            LogMgt.UpdateEntry(EntryNo, Enum::"I2I E-Invoice Event Type"::"Validation Failed", Enum::"I2I E-Invoice Status"::"Validation Error", 0, '', HeaderMgt.GetErrorSummary(Enum::"Sales Document Type"::Invoice, DocumentNo), '', '');
            Commit();
            exit;
        end;

        if not TryBuildInvoiceJSON(DocumentNo, JSONText) then begin
            MarkBuildFailed(Enum::"Sales Document Type"::Invoice, DocumentNo, EntryNo, GetLastErrorText());
            exit;
        end;
        SubmitDocument(EntryNo, DocumentNo, ClientTransmissionID, JSONText, Enum::"Sales Document Type"::Invoice);
    end;

    local procedure ProcessCreditMemo(EntryNo: Integer; DocumentNo: Code[20]; ClientTransmissionID: Text[100])
    var
        HeaderMgt: Codeunit "I2I E-Invoice Header Mgt.";
        LogMgt: Codeunit "I2I E-Invoice Log Mgt.";
        JSONText: Text;
    begin
        // Refresh the E-Invoice header/lines from the posted document and run the BC checks.
        if not HeaderMgt.RefreshSnapshot(Enum::"Sales Document Type"::"Credit Memo", DocumentNo) then begin
            SetDocumentStatus(Enum::"Sales Document Type"::"Credit Memo", DocumentNo, Enum::"I2I E-Invoice Status"::"Validation Error");
            LogMgt.UpdateEntry(EntryNo, Enum::"I2I E-Invoice Event Type"::"Validation Failed", Enum::"I2I E-Invoice Status"::"Validation Error", 0, '', HeaderMgt.GetErrorSummary(Enum::"Sales Document Type"::"Credit Memo", DocumentNo), '', '');
            Commit();
            exit;
        end;

        if not TryBuildCreditMemoJSON(DocumentNo, JSONText) then begin
            MarkBuildFailed(Enum::"Sales Document Type"::"Credit Memo", DocumentNo, EntryNo, GetLastErrorText());
            exit;
        end;
        SubmitDocument(EntryNo, DocumentNo, ClientTransmissionID, JSONText, Enum::"Sales Document Type"::"Credit Memo");
    end;

    [TryFunction]
    local procedure TryBuildInvoiceJSON(DocumentNo: Code[20]; var JSONText: Text)
    var
        JSONBuilder: Codeunit "I2I E-Inv. JSON Builder";
    begin
        JSONText := JSONBuilder.BuildInvoiceJSON(DocumentNo);
    end;

    [TryFunction]
    local procedure TryBuildCreditMemoJSON(DocumentNo: Code[20]; var JSONText: Text)
    var
        JSONBuilder: Codeunit "I2I E-Inv. JSON Builder";
    begin
        JSONText := JSONBuilder.BuildCrMemoJSON(DocumentNo);
    end;

    local procedure MarkBuildFailed(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; EntryNo: Integer; ErrorMessage: Text)
    var
        InvoiceHeader: Record "Sales Invoice Header";
        CreditMemoHeader: Record "Sales Cr.Memo Header";
        LogMgt: Codeunit "I2I E-Invoice Log Mgt.";
    begin
        case DocumentType of
            DocumentType::Invoice:
                begin
                    InvoiceHeader.Get(DocumentNo);
                    InvoiceHeader."I2I E-Invoice Status" := InvoiceHeader."I2I E-Invoice Status"::Error;
                    InvoiceHeader.Modify();
                end;
            DocumentType::"Credit Memo":
                begin
                    CreditMemoHeader.Get(DocumentNo);
                    CreditMemoHeader."I2I E-Invoice Status" := CreditMemoHeader."I2I E-Invoice Status"::Error;
                    CreditMemoHeader.Modify();
                end;
        end;

        LogMgt.UpdateEntry(EntryNo, Enum::"I2I E-Invoice Event Type"::"Validation Failed", Enum::"I2I E-Invoice Status"::Error, 0, '', ErrorMessage, '', '');
        Commit();
    end;

    // DPW Save Documents (POST /enriched/v0.1/document/save, asynchronous): saves the document and generates
    // the e-invoice in the same step. Answer: { "referenceId": "..." }.
    // The REPORT job then polls the reference status (validation report, Peppol / authority result).
    // With Setup "Skip Save" (documents saved by another process) only Generate E-Invoice is called.
    local procedure SubmitDocument(EntryNo: Integer; DocumentNo: Code[20]; ClientTransmissionID: Text[100]; JSONText: Text; DocumentType: Enum "Sales Document Type")
    var
        Setup: Record "I2I E-Invoice Setup";
        LogMgt: Codeunit "I2I E-Invoice Log Mgt.";
        JSONBuilder: Codeunit "I2I E-Inv. JSON Builder";
        ResponseText: Text;
        HTTPStatusCode: Integer;
        StepText: Text;
        EventType: Enum "I2I E-Invoice Event Type";
    begin
        if not Setup.Get() then
            Clear(Setup);
        LogMgt.UpdateEntry(EntryNo, EventType::"Request Sent", Enum::"I2I E-Invoice Status"::"In Progress", 0, '', '', JSONText, '');
        Commit();

        if Setup."I2I Skip Save" then begin
            StepText := GenerateFailedTxt;
            HTTPStatusCode := EInvoiceAPI.GenerateEInvoice(JSONBuilder.BuildCriteriaJSON(DocumentType, DocumentNo), ResponseText);
        end else begin
            StepText := SaveFailedTxt;
            HTTPStatusCode := EInvoiceAPI.SaveDocument(JSONText, ResponseText);
        end;
        if (not IsSuccess(HTTPStatusCode)) or (ReadText(ResponseText, 'referenceId') = '') or HasErrors(ResponseText) then begin
            HandleFailure(EntryNo, DocumentNo, DocumentType, HTTPStatusCode, JSONText, ResponseText, StepText);
            exit;
        end;
        HandleGenerateAccepted(EntryNo, DocumentNo, DocumentType, HTTPStatusCode, JSONText, ResponseText);
    end;

    local procedure HandleGenerateAccepted(EntryNo: Integer; DocumentNo: Code[20]; DocumentType: Enum "Sales Document Type"; HTTPStatusCode: Integer; RequestPayload: Text; ResponsePayload: Text)
    var
        HeaderMgt: Codeunit "I2I E-Invoice Header Mgt.";
        LogMgt: Codeunit "I2I E-Invoice Log Mgt.";
        ReferenceId: Text;
        MessageText: Text;
    begin
        ReferenceId := ReadText(ResponsePayload, 'referenceId');
        MessageText := StrSubstNo(GenerateAcceptedMsg, ReferenceId);
        SetDocumentStatus(DocumentType, DocumentNo, Enum::"I2I E-Invoice Status"::"In Progress");
        LogMgt.UpdateEntry(EntryNo, Enum::"I2I E-Invoice Event Type"::Receipt, Enum::"I2I E-Invoice Status"::"In Progress", HTTPStatusCode, ReferenceId, MessageText, '', ResponsePayload);
        HeaderMgt.RecordSubmission(DocumentType, DocumentNo, RequestPayload, ResponsePayload, HTTPStatusCode, ReferenceId, MessageText);
        Commit();
    end;

    // Save or Generate did not succeed.
    //   ASP errors (errors[] / status ER) or 400 / 409 / 422 = the document was refused -> Rejected (fix and Reset to Open).
    //   401 / 403 = setup problem -> Technical Error.
    //   0 / 408 / 429 / 5xx = temporary -> retried while technical retries remain.
    local procedure HandleFailure(EntryNo: Integer; DocumentNo: Code[20]; DocumentType: Enum "Sales Document Type"; HTTPStatusCode: Integer; RequestPayload: Text; ResponsePayload: Text; StepText: Text)
    var
        HeaderMgt: Codeunit "I2I E-Invoice Header Mgt.";
        LogMgt: Codeunit "I2I E-Invoice Log Mgt.";
        EventType: Enum "I2I E-Invoice Event Type";
        DocumentStatus: Enum "I2I E-Invoice Status";
        LogStatus: Enum "I2I E-Invoice Status";
        MessageText: Text;
        ErrorText: Text;
    begin
        ErrorText := ReadErrors(ResponsePayload);
        case true of
            IsSuccess(HTTPStatusCode) or (HTTPStatusCode in [400, 409, 422]):
                begin
                    EventType := EventType::Rejected;
                    DocumentStatus := DocumentStatus::Rejected;
                    LogStatus := LogStatus::Rejected;
                    if ErrorText = '' then
                        ErrorText := EInvoiceAPI.ExplainHttpFailure(HTTPStatusCode, ResponsePayload);
                    MessageText := StepText + ErrorText;
                end;
            HTTPStatusCode in [401, 403, 404, 413, 415]:
                begin
                    EventType := EventType::"Technical Error";
                    DocumentStatus := DocumentStatus::Error;
                    LogStatus := LogStatus::Error;
                    MessageText := StepText + EInvoiceAPI.ExplainHttpFailure(HTTPStatusCode, ResponsePayload);
                end;
            else begin
                EventType := EventType::"Technical Error";
                MessageText := StepText + EInvoiceAPI.ExplainHttpFailure(HTTPStatusCode, ResponsePayload);
                if ((HTTPStatusCode = 0) or (HTTPStatusCode = 408) or (HTTPStatusCode = 429) or (HTTPStatusCode >= 500)) and LogMgt.HasTechnicalRetriesRemaining(EntryNo) then begin
                    DocumentStatus := DocumentStatus::Open;
                    LogStatus := LogStatus::"In Progress";
                end else begin
                    DocumentStatus := DocumentStatus::Error;
                    LogStatus := LogStatus::Error;
                end;
            end;
        end;

        SetDocumentStatus(DocumentType, DocumentNo, DocumentStatus);
        LogMgt.UpdateEntry(EntryNo, EventType, LogStatus, HTTPStatusCode, '', MessageText, '', ResponsePayload);
        HeaderMgt.RecordSubmission(DocumentType, DocumentNo, RequestPayload, ResponsePayload, HTTPStatusCode, '', MessageText);
        Commit();
    end;

    local procedure IsSuccess(HTTPStatusCode: Integer): Boolean
    begin
        exit((HTTPStatusCode >= 200) and (HTTPStatusCode < 300));
    end;

    // ASP refuses a request with "errors": [...] (and status ER), at the root or on a returned document.
    local procedure HasErrors(ResponsePayload: Text): Boolean
    begin
        if UpperCase(ReadText(ResponsePayload, 'status')) = 'ER' then
            exit(true);
        exit(ReadErrors(ResponsePayload) <> '');
    end;

    local procedure SetDocumentStatus(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; DocumentStatus: Enum "I2I E-Invoice Status")
    var
        InvoiceHeader: Record "Sales Invoice Header";
        CreditMemoHeader: Record "Sales Cr.Memo Header";
    begin
        case DocumentType of
            DocumentType::Invoice:
                begin
                    InvoiceHeader.Get(DocumentNo);
                    InvoiceHeader."I2I E-Invoice Status" := DocumentStatus;
                    InvoiceHeader.Modify();
                end;
            DocumentType::"Credit Memo":
                begin
                    CreditMemoHeader.Get(DocumentNo);
                    CreditMemoHeader."I2I E-Invoice Status" := DocumentStatus;
                    CreditMemoHeader.Modify();
                end;
        end;
    end;

    // Reads a value from the response root, from its "data" object, or from the first document of an array answer.
    local procedure GetResponseToken(ResponsePayload: Text; PropertyName: Text; var Token: JsonToken): Boolean
    var
        ResponseJSON: JsonObject;
        ResponseArray: JsonArray;
        DataToken: JsonToken;
    begin
        if ResponseJSON.ReadFrom(ResponsePayload) then begin
            if ResponseJSON.Get(PropertyName, Token) then
                exit(true);
            if ResponseJSON.Get('data', DataToken) then
                if DataToken.IsObject() then
                    exit(DataToken.AsObject().Get(PropertyName, Token));
            exit(false);
        end;
        if ResponseArray.ReadFrom(ResponsePayload) then
            if ResponseArray.Count() > 0 then
                if ResponseArray.Get(0, DataToken) then
                    if DataToken.IsObject() then
                        exit(DataToken.AsObject().Get(PropertyName, Token));
        exit(false);
    end;

    local procedure ReadText(ResponsePayload: Text; PropertyName: Text): Text
    var
        Token: JsonToken;
    begin
        if not GetResponseToken(ResponsePayload, PropertyName, Token) then
            exit('');
        if not Token.IsValue() then
            exit('');
        if Token.AsValue().IsNull() then
            exit('');
        exit(Token.AsValue().AsText());
    end;

    // Joins "errors" as "code: message; ...".
    local procedure ReadErrors(ResponsePayload: Text): Text
    var
        Token: JsonToken;
    begin
        if not GetResponseToken(ResponsePayload, 'errors', Token) then
            exit('');
        exit(EInvoiceAPI.JoinErrors(Token));
    end;

    var
        EInvoiceAPI: Codeunit "I2I E-Invoice API Client";
        SaveFailedTxt: Label 'ASP did not save the document: ';
        GenerateFailedTxt: Label 'ASP did not accept Generate E-Invoice: ';
        GenerateAcceptedMsg: Label 'Accepted by ASP (save and generate). Reference ID %1. The validation and Peppol / authority result is checked by the REPORT job.', Comment = '%1 = reference id';
}
