codeunit 50206 "I2I E-Invoice Report Job"
{
    // Polls ASP for documents whose E-Invoice generation was requested (log entry: Event Type = Receipt,
    // Status = In Progress, Transmission ID = Generate referenceId).
    //   1. Generate E-Invoice Status (GET /enriched/v0.1/reference/status?referenceId=...) until the request is
    //      processed: YNS / IP = wait, ER = rejected, P / PE = processed (document result in the answer).
    //   2. After P / PE: E-Invoice Response (POST /enriched/v0.1/eInvoice/response) for the latest Peppol,
    //      C3 (buyer) and C5 (tax authority) result, until the result is final.
    // Documents that are not final are checked again on the next run.
    Permissions = tabledata "Sales Invoice Header" = RM, tabledata "Sales Cr.Memo Header" = RM, tabledata "I2I E-Invoice Log Entry" = RIM;

    trigger OnRun()
    var
        LogEntry: Record "I2I E-Invoice Log Entry";
        EntryNos: List of [Integer];
        EntryNo: Integer;
    begin
        LogEntry.SetRange("I2I Event Type", LogEntry."I2I Event Type"::Receipt);
        LogEntry.SetRange("I2I Status", LogEntry."I2I Status"::"In Progress");
        LogEntry.SetFilter("I2I Transmission ID", '<>%1', '');
        if LogEntry.FindSet() then
            repeat
                EntryNos.Add(LogEntry."I2I Entry No.");
            until (LogEntry.Next() = 0) or (EntryNos.Count() >= 50);

        foreach EntryNo in EntryNos do
            CheckDocumentStatus(EntryNo);
    end;

    // Check one document now (E-Invoice page). Returns false when generation was never requested in ASP
    // (no reference ID). A document that is still being processed is polled as usual; a finished one is refreshed.
    procedure CheckDocument(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]): Boolean
    var
        LogEntry: Record "I2I E-Invoice Log Entry";
    begin
        LogEntry.SetRange("I2I Document Type", DocumentType);
        LogEntry.SetRange("I2I Document No.", DocumentNo);
        LogEntry.SetRange("I2I Event Type", LogEntry."I2I Event Type"::Receipt);
        LogEntry.SetRange("I2I Status", LogEntry."I2I Status"::"In Progress");
        LogEntry.SetFilter("I2I Transmission ID", '<>%1', '');
        if LogEntry.FindLast() then begin
            CheckDocumentStatus(LogEntry."I2I Entry No.");
            exit(true);
        end;
        exit(RefreshDocument(DocumentType, DocumentNo));
    end;

    // A document whose send entry is already closed (final result reached): ask ASP again (E-Invoice Response)
    // and refresh the ASP result on the E-Invoice.
    local procedure RefreshDocument(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]): Boolean
    var
        LogEntry: Record "I2I E-Invoice Log Entry";
        EInvoiceHeader: Record "I2I E-Invoice Header";
        LogMgt: Codeunit "I2I E-Invoice Log Mgt.";
        HeaderMgt: Codeunit "I2I E-Invoice Header Mgt.";
        Status: Enum "I2I E-Invoice Status";
        NewStatus: Enum "I2I E-Invoice Status";
        ReferenceId: Text;
        ResponseText: Text;
        ASPStatus: Text;
        StateText: Text;
        HTTPStatusCode: Integer;
        SendEntryNo: Integer;
    begin
        LogEntry.SetRange("I2I Document Type", DocumentType);
        LogEntry.SetRange("I2I Document No.", DocumentNo);
        LogEntry.SetFilter("I2I Transmission ID", '<>%1', '');
        if LogEntry.FindLast() then begin
            SendEntryNo := LogEntry."I2I Entry No.";
            ReferenceId := LogEntry."I2I Transmission ID";
        end;
        if ReferenceId = '' then
            if HeaderMgt.FindHeader(DocumentType, DocumentNo, EInvoiceHeader) then
                ReferenceId := EInvoiceHeader."Complyance Document ID";
        if ReferenceId = '' then
            exit(false);

        HTTPStatusCode := CallStatusApi(DocumentType, DocumentNo, ReferenceId, ResponseText);
        if not IsStatusAnswer(HTTPStatusCode, ResponseText) then
            Error(StatusCheckFailedErr, DocumentType, DocumentNo, EInvoiceAPI.ExplainHttpFailure(HTTPStatusCode, ResponseText));

        Status := HeaderMgt.GetPostedStatus(DocumentType, DocumentNo);
        if HeaderMgt.EvaluateASPResult(ResponseText, DocumentNo, ASPStatus, NewStatus, StateText) then begin
            Status := NewStatus;
            HeaderMgt.RecordFinalState(DocumentType, DocumentNo, StateText, ResponseText, StrSubstNo(FinalStateMsg, StateText));
            HeaderMgt.SetPostedStatus(DocumentType, DocumentNo, Status);
        end else
            if ASPStatus = '' then
                Error(StatusUnreadableErr, DocumentType, DocumentNo);
        HeaderMgt.RecordStatusCheck(DocumentType, DocumentNo, ResponseText);
        if SendEntryNo <> 0 then
            LogMgt.InsertStatusEntry(SendEntryNo, Status, StrSubstNo(RefreshedMsg, StateText), ResponseText, '');
        Commit();
        exit(true);
    end;

    local procedure CheckDocumentStatus(EntryNo: Integer)
    var
        LogEntry: Record "I2I E-Invoice Log Entry";
        LogMgt: Codeunit "I2I E-Invoice Log Mgt.";
        HeaderMgt: Codeunit "I2I E-Invoice Header Mgt.";
        Status: Enum "I2I E-Invoice Status";
        ResponseText: Text;
        ASPStatus: Text;
        StateText: Text;
        MessageText: Text;
        HTTPStatusCode: Integer;
        ReportEntryNo: Integer;
    begin
        LogEntry.Get(EntryNo);
        HTTPStatusCode := CallStatusApi(LogEntry."I2I Document Type", LogEntry."I2I Document No.", LogEntry."I2I Transmission ID", ResponseText);

        if HTTPStatusCode = 404 then begin
            Status := Status::Error;
            MessageText := StrSubstNo(NotFoundMsg, LogEntry."I2I Transmission ID");
        end else begin
            if not IsStatusAnswer(HTTPStatusCode, ResponseText) then
                exit; // temporary problem - try again on the next run
            if not HeaderMgt.EvaluateASPResult(ResponseText, LogEntry."I2I Document No.", ASPStatus, Status, StateText) then begin
                // Not final yet (YNS / IP, or processed but waiting for Peppol / C5): keep the latest result and check again later.
                if ASPStatus <> '' then
                    HeaderMgt.RecordStatusCheck(LogEntry."I2I Document Type", LogEntry."I2I Document No.", ResponseText);
                Commit();
                exit;
            end;
            MessageText := StrSubstNo(FinalStateMsg, StateText);
        end;

        ReportEntryNo := LogMgt.InsertStatusEntry(EntryNo, Status, MessageText, ResponseText, '');
        // Close the send entry so it is not polled again.
        LogMgt.UpdateEntry(EntryNo, LogEntry."I2I Event Type", Status, 0, '', MessageText, '', '');
        SetDocumentStatus(LogEntry."I2I Document Type", LogEntry."I2I Document No.", ReportEntryNo, Status);
        if HTTPStatusCode = 404 then
            HeaderMgt.RecordTechnicalError(LogEntry."I2I Document Type", LogEntry."I2I Document No.", HTTPStatusCode, MessageText)
        else begin
            HeaderMgt.RecordFinalState(LogEntry."I2I Document Type", LogEntry."I2I Document No.", StateText, ResponseText, MessageText);
            HeaderMgt.RecordStatusCheck(LogEntry."I2I Document Type", LogEntry."I2I Document No.", ResponseText);
        end;
        Commit();
    end;

    // Before the generate request is processed: Generate E-Invoice Status by reference ID.
    // Once ASP reported P / PE (stored as ASP Status on the E-Invoice): E-Invoice Response by document key,
    // which returns the latest Peppol / C3 / C5 result.
    // 2xx, or an HTTP 400 that carries a status answer: DPW returns P / PE / ER reference status with HTTP 400.
    local procedure IsStatusAnswer(HTTPStatusCode: Integer; ResponseText: Text): Boolean
    var
        Root: JsonObject;
        Token: JsonToken;
    begin
        if (HTTPStatusCode >= 200) and (HTTPStatusCode < 300) then
            exit(true);
        if HTTPStatusCode <> 400 then
            exit(false);
        if not Root.ReadFrom(ResponseText) then
            exit(false);
        exit(Root.Get('status', Token));
    end;

    local procedure CallStatusApi(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; ReferenceId: Text; var ResponseText: Text): Integer
    var
        EInvoiceHeader: Record "I2I E-Invoice Header";
        HeaderMgt: Codeunit "I2I E-Invoice Header Mgt.";
        JSONBuilder: Codeunit "I2I E-Inv. JSON Builder";
    begin
        if HeaderMgt.FindHeader(DocumentType, DocumentNo, EInvoiceHeader) then
            if UpperCase(EInvoiceHeader."Complyance State") in ['P', 'PE'] then
                exit(EInvoiceAPI.GetEInvoiceResponse(JSONBuilder.BuildCriteriaJSON(DocumentType, DocumentNo), ResponseText));
        exit(EInvoiceAPI.GetReferenceStatus(ReferenceId, ResponseText));
    end;

    local procedure SetDocumentStatus(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; EntryNo: Integer; Status: Enum "I2I E-Invoice Status")
    var
        LogEntry: Record "I2I E-Invoice Log Entry";
        InvoiceHeader: Record "Sales Invoice Header";
        CreditMemoHeader: Record "Sales Cr.Memo Header";
    begin
        // Only the newest log entry may change the document status.
        LogEntry.SetRange("I2I Document Type", DocumentType);
        LogEntry.SetRange("I2I Document No.", DocumentNo);
        if LogEntry.FindLast() then
            if LogEntry."I2I Entry No." <> EntryNo then
                exit;

        case DocumentType of
            DocumentType::Invoice:
                if InvoiceHeader.Get(DocumentNo) then begin
                    InvoiceHeader."I2I E-Invoice Status" := Status;
                    InvoiceHeader.Modify();
                end;
            DocumentType::"Credit Memo":
                if CreditMemoHeader.Get(DocumentNo) then begin
                    CreditMemoHeader."I2I E-Invoice Status" := Status;
                    CreditMemoHeader.Modify();
                end;
        end;
    end;

    var
        EInvoiceAPI: Codeunit "I2I E-Invoice API Client";
        FinalStateMsg: Label 'ASP final result: %1', Comment = '%1 = ASP status / Peppol / C3 / C5';
        RefreshedMsg: Label 'Status refreshed. ASP result: %1', Comment = '%1 = ASP status / Peppol / C3 / C5';
        StatusCheckFailedErr: Label 'The status of %1 %2 could not be checked. %3', Comment = '%1 = document type, %2 = no., %3 = explanation';
        StatusUnreadableErr: Label 'ASP answered for %1 %2, but the answer has no status. Open Log Entries to see the response.', Comment = '%1 = document type, %2 = no.';
        NotFoundMsg: Label 'ASP has no generate request with reference ID %1.', Comment = '%1 = reference id';
}
