codeunit 50210 "I2I E-Invoice Post Validator"
{
    // Posting checks (logic L01, L12, L13) and queueing of posted documents for sending (L11).
    Permissions = tabledata "Sales Invoice Header" = RM, tabledata "Sales Cr.Memo Header" = RM;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Sales-Post", 'OnBeforePostSalesDoc', '', false, false)]
    local procedure ValidateSalesDocumentBeforePosting(var SalesHeader: Record "Sales Header"; CommitIsSuppressed: Boolean; PreviewMode: Boolean; var HideProgressWindow: Boolean; var IsHandled: Boolean; var CalledBy: Integer)
    var
        Validator: Codeunit "I2I E-Invoice Validator";
        Helper: Codeunit "I2I E-Inv. Data Helper";
        ReasonCode: Record "Reason Code";
        ReasonCodesPage: Page "Reason Codes";
        Errors: List of [Text];
    begin
        if not (SalesHeader."Document Type" in [SalesHeader."Document Type"::Order, SalesHeader."Document Type"::Invoice,
                                                 SalesHeader."Document Type"::"Credit Memo", SalesHeader."Document Type"::"Return Order"]) then
            exit;
        // Orders / return orders posted as Ship or Receive only create no invoice or credit memo.
        if (SalesHeader."Document Type" in [SalesHeader."Document Type"::Order, SalesHeader."Document Type"::"Return Order"]) and
           not SalesHeader.Invoice
        then
            exit;
        if not IsEInvoicingActive(SalesHeader."Posting Date") then
            exit;
        if (SalesHeader."Document Type" = SalesHeader."Document Type"::"Credit Memo") and
           (Helper.GetCreditNoteReason(SalesHeader."Reason Code") = '')
        then begin
            ReasonCode.SetFilter("I2I Credit Note Reason", '<>%1', ReasonCode."I2I Credit Note Reason"::" ");
            if not ReasonCode.FindFirst() then
                Error(NoCreditNoteReasonCodesErr);

            ReasonCodesPage.SetTableView(ReasonCode);
            ReasonCodesPage.LookupMode(true);
            if ReasonCodesPage.RunModal() <> Action::LookupOK then
                Error(CreditNoteReasonSelectionCancelledErr);

            ReasonCodesPage.GetRecord(ReasonCode);
            SalesHeader.Validate("Reason Code", ReasonCode.Code);
        end;
        // Full mandatory + conditional check (errors only; optional warnings never block).
        if not Validator.CheckBeforePosting(SalesHeader, Errors) then
            Error(PostingBlockedErr, Validator.FormatValidationErrors(Errors));
    end;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Sales-Post", 'OnAfterPostSalesDoc', '', false, false)]
    local procedure SetEInvoiceStatusOpenAfterPosting(var SalesHeader: Record "Sales Header"; var GenJnlPostLine: Codeunit "Gen. Jnl.-Post Line"; SalesShptHdrNo: Code[20]; RetRcpHdrNo: Code[20]; SalesInvHdrNo: Code[20]; SalesCrMemoHdrNo: Code[20]; CommitIsSuppressed: Boolean; InvtPickPutaway: Boolean; var CustLedgerEntry: Record "Cust. Ledger Entry"; WhseShip: Boolean; WhseReceiv: Boolean; PreviewMode: Boolean)
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        SalesCrMemoHeader: Record "Sales Cr.Memo Header";
    begin
        // Every posted invoice / credit memo inside the e-invoicing scope is queued (Open) for the send job.
        if PreviewMode then
            exit;

        if SalesInvHdrNo <> '' then
            if SalesInvoiceHeader.Get(SalesInvHdrNo) then
                if IsEInvoicingActive(SalesInvoiceHeader."Posting Date") then begin
                    SalesInvoiceHeader."I2I E-Invoice Status" := SalesInvoiceHeader."I2I E-Invoice Status"::Open;
                    SalesInvoiceHeader.Modify();
                end;

        if SalesCrMemoHdrNo <> '' then
            if SalesCrMemoHeader.Get(SalesCrMemoHdrNo) then
                if IsEInvoicingActive(SalesCrMemoHeader."Posting Date") then begin
                    SalesCrMemoHeader."I2I E-Invoice Status" := SalesCrMemoHeader."I2I E-Invoice Status"::Open;
                    SalesCrMemoHeader.Modify();
                end;
    end;

    // Shared scope rule (Data Helper): Enabled, and in PROD on/after the Go-Live Date (STAGE / UAT: not blocked by it).
    local procedure IsEInvoicingActive(PostingDate: Date): Boolean
    var
        Helper: Codeunit "I2I E-Inv. Data Helper";
    begin
        exit(Helper.IsEInvoicingActive(PostingDate));
    end;

    var
        PostingBlockedErr: Label 'Posting was stopped. Fix the following for e-invoicing:%1', Comment = '%1 = list of errors';
        NoCreditNoteReasonCodesErr: Label 'No reason codes are configured with a Credit Note Reason. Configure one on the Reason Codes page before posting a credit memo.';
        CreditNoteReasonSelectionCancelledErr: Label 'Posting was cancelled. Select a reason code to continue.';
}
