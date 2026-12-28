codeunit 50235 "I2I Correct Invoice Events"
{
    SingleInstance = true;

    var
        SelectedReasonCode: Code[10];
        SelectedInvoiceNo: Code[20];
        SelectedTransactionType: Code[20];
        ReasonCodeRequiredErr: Label 'You must select a reason code to correct or cancel this invoice.';
        NoCreditNoteReasonCodesErr: Label 'No reason codes are configured with a Credit Note Reason. Configure one on the Reason Codes page before correcting or cancelling an invoice.';

    [EventSubscriber(ObjectType::Page, Page::"Posted Sales Invoice", 'OnBeforeActionEvent', 'CorrectInvoice', false, false)]
    local procedure PostedSalesInvoiceOnBeforeCorrect(var Rec: Record "Sales Invoice Header")
    begin
        AskReasonCode(Rec);
    end;

    [EventSubscriber(ObjectType::Page, Page::"Posted Sales Invoice", 'OnBeforeActionEvent', 'CancelInvoice', false, false)]
    local procedure PostedSalesInvoiceOnBeforeCancel(var Rec: Record "Sales Invoice Header")
    begin
        AskReasonCode(Rec);
    end;

    [EventSubscriber(ObjectType::Page, Page::"Posted Sales Invoices", 'OnBeforeActionEvent', 'CorrectInvoice', false, false)]
    local procedure PostedSalesInvoicesOnBeforeCorrect(var Rec: Record "Sales Invoice Header")
    begin
        AskReasonCode(Rec);
    end;

    [EventSubscriber(ObjectType::Page, Page::"Posted Sales Invoices", 'OnBeforeActionEvent', 'CancelInvoice', false, false)]
    local procedure PostedSalesInvoicesOnBeforeCancel(var Rec: Record "Sales Invoice Header")
    begin
        AskReasonCode(Rec);
    end;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Correct Posted Sales Invoice", 'OnAfterCreateCorrectiveSalesCrMemo', '', false, false)]
    local procedure SetReasonCodeOnCorrectiveCrMemo(SalesInvoiceHeader: Record "Sales Invoice Header"; var SalesHeader: Record "Sales Header"; var CancellingOnly: Boolean)
    begin
        if SelectedReasonCode = '' then
            exit;

        if SelectedInvoiceNo <> SalesInvoiceHeader."No." then begin
            ClearSelection();
            exit;
        end;

        SalesHeader.Validate("Reason Code", SelectedReasonCode);
        SalesHeader.Validate("Transaction Type", SelectedTransactionType);
        SalesHeader.Modify(true);
        ClearSelection();
    end;

    local procedure AskReasonCode(SalesInvoiceHeader: Record "Sales Invoice Header")
    var
        ReasonCode: Record "Reason Code";
        ReasonCodesPage: Page "Reason Codes";
    begin
        ClearSelection();

        ReasonCode.SetFilter("I2I Credit Note Reason", '<>%1', ReasonCode."I2I Credit Note Reason"::" ");
        if not ReasonCode.FindFirst() then
            Error(NoCreditNoteReasonCodesErr);

        ReasonCodesPage.SetTableView(ReasonCode);
        ReasonCodesPage.LookupMode(true);
        if ReasonCodesPage.RunModal() <> Action::LookupOK then
            Error(ReasonCodeRequiredErr);

        ReasonCodesPage.GetRecord(ReasonCode);
        if ReasonCode.Code = '' then
            Error(ReasonCodeRequiredErr);

        SelectedReasonCode := ReasonCode.Code;
        SelectedInvoiceNo := SalesInvoiceHeader."No.";
        SelectedTransactionType := SalesInvoiceHeader."Transaction Type";
    end;

    local procedure ClearSelection()
    begin
        Clear(SelectedReasonCode);
        Clear(SelectedInvoiceNo);
        Clear(SelectedTransactionType);
    end;
}
