codeunit 50214 "I2I E-Inv. Error Display"
{
    // Shows e-invoice check results on BC's standard Error Messages page:
    //   Error   rows = mandatory / conditional mandatory fields (block posting and sending)
    //   Warning rows = optional fields (heads-up only)
    // Each row is linked to the record to fix; "Open Related Record" jumps straight to it.

    procedure ShowValidationResult(Errors: List of [Text]; ErrorTableNos: List of [Integer]; ErrorSystemIds: List of [Guid]; Warnings: List of [Text]; WarningTableNos: List of [Integer]; WarningSystemIds: List of [Guid])
    var
        TempErrorMessage: Record "Error Message" temporary;
        ErrorMessages: Page "Error Messages";
    begin
        if (Errors.Count() = 0) and (Warnings.Count() = 0) then
            exit;
        LogAll(TempErrorMessage, Errors, ErrorTableNos, ErrorSystemIds, TempErrorMessage."Message Type"::Error);
        LogAll(TempErrorMessage, Warnings, WarningTableNos, WarningSystemIds, TempErrorMessage."Message Type"::Warning);
        ErrorMessages.SetRecords(TempErrorMessage);
        ErrorMessages.Run();
    end;

    // Runs the checks for a posted document and shows errors and warnings, if any.
    // Returns true when there are no errors (warnings do not count).
    procedure CheckPostedDocument(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]; var HasWarnings: Boolean): Boolean
    var
        Validator: Codeunit "I2I E-Invoice Validator";
        Errors: List of [Text];
        ErrorTableNos: List of [Integer];
        ErrorSystemIds: List of [Guid];
        Warnings: List of [Text];
        WarningLineNos: List of [Integer];
        WarningTableNos: List of [Integer];
        WarningSystemIds: List of [Guid];
    begin
        HasWarnings := false;
        case DocumentType of
            DocumentType::Invoice:
                Validator.ValidateInvoice(DocumentNo, Errors);
            DocumentType::"Credit Memo":
                Validator.ValidateCreditMemo(DocumentNo, Errors);
            else
                exit(true);
        end;
        Validator.GetErrorContexts(ErrorTableNos, ErrorSystemIds);
        Validator.GetWarnings(Warnings, WarningLineNos, WarningTableNos, WarningSystemIds);
        HasWarnings := Warnings.Count() > 0;
        ShowValidationResult(Errors, ErrorTableNos, ErrorSystemIds, Warnings, WarningTableNos, WarningSystemIds);
        exit(Errors.Count() = 0);
    end;

    // Same for an unposted sales document (Validate E-Invoice action on the sales pages).
    procedure CheckSalesDocument(SalesHeader: Record "Sales Header"; var HasWarnings: Boolean): Boolean
    var
        Validator: Codeunit "I2I E-Invoice Validator";
        Errors: List of [Text];
        ErrorTableNos: List of [Integer];
        ErrorSystemIds: List of [Guid];
        Warnings: List of [Text];
        WarningLineNos: List of [Integer];
        WarningTableNos: List of [Integer];
        WarningSystemIds: List of [Guid];
    begin
        case SalesHeader."Document Type" of
            SalesHeader."Document Type"::Order:
                Validator.ValidateSalesOrder(SalesHeader, Errors);
            SalesHeader."Document Type"::Invoice:
                Validator.ValidateSalesInvoice(SalesHeader, Errors);
            SalesHeader."Document Type"::"Credit Memo", SalesHeader."Document Type"::"Return Order":
                Validator.ValidateSalesCreditMemo(SalesHeader, Errors);
            else
                exit(true);
        end;
        Validator.GetErrorContexts(ErrorTableNos, ErrorSystemIds);
        Validator.GetWarnings(Warnings, WarningLineNos, WarningTableNos, WarningSystemIds);
        HasWarnings := Warnings.Count() > 0;
        ShowValidationResult(Errors, ErrorTableNos, ErrorSystemIds, Warnings, WarningTableNos, WarningSystemIds);
        exit(Errors.Count() = 0);
    end;

    local procedure LogAll(var TempErrorMessage: Record "Error Message" temporary; Texts: List of [Text]; TableNos: List of [Integer]; SystemIds: List of [Guid]; MessageType: Option Error,Warning,Information)
    var
        RecRef: RecordRef;
        Index: Integer;
        Linked: Boolean;
    begin
        for Index := 1 to Texts.Count() do begin
            Linked := false;
            if (Index <= TableNos.Count()) and (Index <= SystemIds.Count()) then
                if (TableNos.Get(Index) <> 0) and not IsNullGuid(SystemIds.Get(Index)) then begin
                    RecRef.Open(TableNos.Get(Index));
                    if RecRef.GetBySystemId(SystemIds.Get(Index)) then begin
                        TempErrorMessage.LogMessage(RecRef, 0, MessageType, Texts.Get(Index));
                        Linked := true;
                    end;
                    RecRef.Close();
                end;
            if not Linked then
                TempErrorMessage.LogSimpleMessage(MessageType, Texts.Get(Index));
        end;
    end;
}
