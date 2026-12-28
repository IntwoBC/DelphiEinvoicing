codeunit 50203 "I2I E-Invoice Validator"
{
    // E-invoice data check for Aditum (PINT AE via the ASP Tax Global enriched API), classified against the UAE PINT AE data dictionary:
    //   Mandatory             -> error   : blocks posting and sending.
    //   Conditional mandatory -> error   : blocks only when its condition applies (the message says which).
    //   Optional              -> warning : heads-up only, never blocks.
    //
    // BuildProfile runs first and decides which rules apply (credit memo, export, out of scope, volume discount,
    // generic buyer Peppol ID, amount due). Master-data problems are reported once per master record (ReportOnce),
    // and dependent checks are skipped when their prerequisite already failed.
    // Every error / warning remembers the record behind it, so the Error Messages page can open it directly.

    var
        Helper: Codeunit "I2I E-Inv. Data Helper";
        ErrorLineNos: List of [Integer];
        ErrorTableNos: List of [Integer];
        ErrorSystemIds: List of [Guid];
        Warnings: List of [Text];
        WarningLineNos: List of [Integer];
        WarningTableNos: List of [Integer];
        WarningSystemIds: List of [Guid];
        CollectWarnings: Boolean;
        ReportedKeys: List of [Text];
        CurrentLineNo: Integer;
        ContextTableNo: Integer;
        ContextSystemId: Guid;
        DocumentTableNo: Integer;
        DocumentSystemId: Guid;
        // Document profile, filled by BuildProfile before any check runs
        IsCreditMemoDoc: Boolean;
        IsExportDoc: Boolean;
        IsOutOfScopeDoc: Boolean;
        IsVolumeDiscount: Boolean;
        UsesGenericBuyerID: Boolean;
        BuyerCountryISO: Code[10];
        AmountDue: Decimal;
        ReportableLineCount: Integer;
        // Message templates
        MandatoryErr: Label '%1: %2 (%3) is mandatory. %4', Comment = '%1 = subject, %2 = field, %3 = PINT ID, %4 = how to fix';
        ConditionalErr: Label '%1: %2 (%3) is required because %4. %5', Comment = '%1 = subject, %2 = field, %3 = PINT ID, %4 = condition, %5 = how to fix';
        OptionalWarn: Label '%1: %2 (%3) is optional and not filled. %4', Comment = '%1 = subject, %2 = field, %3 = PINT ID, %4 = benefit / where to fill';
        InvalidValueErr: Label '%1: %2 (%3) "%4" is not valid - %5', Comment = '%1 = subject, %2 = field, %3 = PINT ID, %4 = value, %5 = rule';
        NotSupportedErr: Label '%1: %2', Comment = '%1 = subject, %2 = explanation';
        MissingDocumentErr: Label 'Posted %1 %2 could not be found.', Comment = '%1 = document type, %2 = document no.';
        WrongDocumentTypeErr: Label 'The current document is not a %1.', Comment = '%1 = document type';
        // Subjects
        SellerLbl: Label 'Seller';
        DocumentLbl: Label 'Document';
        CompanyInformationLbl: Label 'Company Information';
        EInvoiceSetupLbl: Label 'E-Invoice Setup';
        BuyerLbl: Label 'Buyer %1', Comment = '%1 = customer no.';
        LineLbl: Label 'Line %1', Comment = '%1 = line no.';
        FirstLineLbl: Label ' (first found on line %1)', Comment = '%1 = line no.';
        PaymentMethodLbl: Label 'Payment Method %1', Comment = '%1 = payment method code';
        ReasonCodeLbl: Label 'Reason Code %1', Comment = '%1 = reason code';
        UnitOfMeasureLbl: Label 'Unit of Measure %1', Comment = '%1 = unit of measure code';
        ItemLbl: Label 'Item %1', Comment = '%1 = item no.';
        VATPostingSetupLbl: Label 'VAT Posting Setup %1 / %2', Comment = '%1 = VAT bus. posting group, %2 = VAT prod. posting group';
        // Field names and texts with parameters
        CurrencyISOCodeLbl: Label 'ISO Code of currency %1', Comment = '%1 = currency code';
        ExchangeRateLbl: Label '%1 exchange rate on %2', Comment = '%1 = tax currency code, %2 = posting date';
        DomesticPeppolConditionLbl: Label 'customer %1 has no Peppol ID of its own and is in the UAE', Comment = '%1 = customer no.';
        ExportPeppolConditionLbl: Label 'customer %1 has no Peppol ID of its own and is outside the UAE', Comment = '%1 = customer no.';
        LineTypeNotSupportedLbl: Label 'line type %1 cannot be e-invoiced. Use a G/L Account, Item, Resource or Charge (Item) line.', Comment = '%1 = line type';
        ZeroRateRuleLbl: Label 'Tax Category %1 needs a rate of 0.', Comment = '%1 = tax category';
        ExportStandardRateHintLbl: Label 'Exports are normally zero-rated (Z). Check %1.', Comment = '%1 = VAT posting setup';

    // =====================================================================================
    // Public entry points
    // =====================================================================================

    procedure ValidateInvoice(DocumentNo: Code[20]; var Errors: List of [Text]): Boolean
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        TempSalesHeader: Record "Sales Header" temporary;
        TempSalesLine: Record "Sales Line" temporary;
    begin
        ResetTracking(true);
        if not SalesInvoiceHeader.Get(DocumentNo) then begin
            AddError(Errors, StrSubstNo(MissingDocumentErr, 'sales invoice', DocumentNo));
            exit(false);
        end;
        SetDocumentContext(Database::"Sales Invoice Header", SalesInvoiceHeader.SystemId);
        Helper.CopyPostedInvoice(SalesInvoiceHeader, TempSalesHeader, TempSalesLine);
        ValidateDocument(TempSalesHeader, TempSalesLine, false, Errors);
        exit(Errors.Count() = 0);
    end;

    procedure ValidateCreditMemo(DocumentNo: Code[20]; var Errors: List of [Text]): Boolean
    var
        SalesCrMemoHeader: Record "Sales Cr.Memo Header";
        TempSalesHeader: Record "Sales Header" temporary;
        TempSalesLine: Record "Sales Line" temporary;
    begin
        ResetTracking(true);
        if not SalesCrMemoHeader.Get(DocumentNo) then begin
            AddError(Errors, StrSubstNo(MissingDocumentErr, 'sales credit memo', DocumentNo));
            exit(false);
        end;
        SetDocumentContext(Database::"Sales Cr.Memo Header", SalesCrMemoHeader.SystemId);
        Helper.CopyPostedCreditMemo(SalesCrMemoHeader, TempSalesHeader, TempSalesLine);
        ValidateDocument(TempSalesHeader, TempSalesLine, true, Errors);
        exit(Errors.Count() = 0);
    end;

    procedure ValidateSalesOrder(SalesHeader: Record "Sales Header"; var Errors: List of [Text]): Boolean
    begin
        ResetTracking(true);
        if SalesHeader."Document Type" <> SalesHeader."Document Type"::Order then begin
            AddError(Errors, StrSubstNo(WrongDocumentTypeErr, 'sales order'));
            exit(false);
        end;
        ValidateUnpostedDocument(SalesHeader, false, Errors);
        exit(Errors.Count() = 0);
    end;

    procedure ValidateSalesInvoice(SalesHeader: Record "Sales Header"; var Errors: List of [Text]): Boolean
    begin
        ResetTracking(true);
        if SalesHeader."Document Type" <> SalesHeader."Document Type"::Invoice then begin
            AddError(Errors, StrSubstNo(WrongDocumentTypeErr, 'sales invoice'));
            exit(false);
        end;
        ValidateUnpostedDocument(SalesHeader, false, Errors);
        exit(Errors.Count() = 0);
    end;

    procedure ValidateSalesCreditMemo(SalesHeader: Record "Sales Header"; var Errors: List of [Text]): Boolean
    begin
        ResetTracking(true);
        if not (SalesHeader."Document Type" in [SalesHeader."Document Type"::"Credit Memo", SalesHeader."Document Type"::"Return Order"]) then begin
            AddError(Errors, StrSubstNo(WrongDocumentTypeErr, 'sales credit memo'));
            exit(false);
        end;
        ValidateUnpostedDocument(SalesHeader, true, Errors);
        exit(Errors.Count() = 0);
    end;

    // Posting block: mandatory + conditional checks only. Optional warnings never block posting, so they are not collected.
    procedure CheckBeforePosting(SalesHeader: Record "Sales Header"; var Errors: List of [Text]): Boolean
    begin
        ResetTracking(false);
        ValidateUnpostedDocument(SalesHeader, SalesHeader."Document Type" in [SalesHeader."Document Type"::"Credit Memo", SalesHeader."Document Type"::"Return Order"],
            Errors);
        exit(Errors.Count() = 0);
    end;

    procedure GetErrorLineNos(var LineNos: List of [Integer])
    begin
        LineNos := ErrorLineNos;
    end;

    procedure GetErrorContexts(var TableNos: List of [Integer]; var SystemIds: List of [Guid])
    begin
        TableNos := ErrorTableNos;
        SystemIds := ErrorSystemIds;
    end;

    procedure GetWarnings(var WarningTexts: List of [Text]; var LineNos: List of [Integer]; var TableNos: List of [Integer]; var SystemIds: List of [Guid])
    begin
        WarningTexts := Warnings;
        LineNos := WarningLineNos;
        TableNos := WarningTableNos;
        SystemIds := WarningSystemIds;
    end;

    // Numbered list with real line breaks (a backslash is only a line break inside the Error/Message template itself).
    procedure FormatValidationErrors(Errors: List of [Text]): Text
    var
        LineBreak: Text[2];
        ErrorMessage: Text;
        ErrorText: Text;
        Counter: Integer;
    begin
        LineBreak[1] := 13;
        LineBreak[2] := 10;
        foreach ErrorMessage in Errors do begin
            Counter += 1;
            ErrorText += LineBreak + Format(Counter) + '. ' + ErrorMessage;
        end;
        exit(ErrorText);
    end;

    procedure GetBuyerTRN(var TempSalesHeader: Record "Sales Header" temporary; CountryISO: Code[10]): Text
    begin
        if (CountryISO = 'AE') and Helper.IsValidTRN(TempSalesHeader."VAT Registration No.") then
            exit(Helper.CleanTRN(TempSalesHeader."VAT Registration No."));
        exit('');
    end;

    // =====================================================================================
    // Document
    // =====================================================================================

    local procedure ValidateUnpostedDocument(SalesHeader: Record "Sales Header"; IsCreditMemo: Boolean; var Errors: List of [Text])
    var
        TempSalesHeader: Record "Sales Header" temporary;
        TempSalesLine: Record "Sales Line" temporary;
    begin
        SetDocumentContext(Database::"Sales Header", SalesHeader.SystemId);
        Helper.CopySalesDocument(SalesHeader, TempSalesHeader, TempSalesLine);
        ValidateDocument(TempSalesHeader, TempSalesLine, IsCreditMemo, Errors);
    end;

    local procedure ValidateDocument(var TempSalesHeader: Record "Sales Header" temporary; var TempSalesLine: Record "Sales Line" temporary; IsCreditMemo: Boolean; var Errors: List of [Text])
    begin
        BuildProfile(TempSalesHeader, TempSalesLine, IsCreditMemo);

        SetContext(DocumentTableNo, DocumentSystemId);
        if ReportableLineCount = 0 then begin
            Mandatory(Errors, DocumentLbl, 'At least one invoice line', 'IBG-25', 'Add a line with a quantity and amount.');
            exit;
        end;

        CheckSeller(Errors);
        CheckBuyer(TempSalesHeader, Errors);
        CheckDelivery(TempSalesHeader, Errors);
        CheckCurrency(TempSalesHeader, Errors);
        CheckPeriod(TempSalesHeader, Errors);
        if IsCreditMemoDoc then
            CheckCreditMemo(TempSalesHeader, Errors)
        else
            CheckPayment(TempSalesHeader, Errors);

        TempSalesLine.Reset();
        if TempSalesLine.FindSet() then
            repeat
                if Helper.IsReportableLine(TempSalesLine) then
                    CheckLine(TempSalesLine, Errors);
            until TempSalesLine.Next() = 0;
        CurrentLineNo := 0;
        SetContext(DocumentTableNo, DocumentSystemId);
    end;

    local procedure BuildProfile(var TempSalesHeader: Record "Sales Header" temporary; var TempSalesLine: Record "Sales Line" temporary; IsCreditMemo: Boolean)
    var
        Customer: Record Customer;
        Scheme: Text;
        ParticipantID: Text;
        ShipToCountryISO: Code[10];
        TaxCategory: Code[10];
        LineAmountTotal: Decimal;
        TaxableLines: Integer;
        NonTaxableLines: Integer;
        UncategorisedLines: Integer;
    begin
        IsCreditMemoDoc := IsCreditMemo;

        // Export: buyer or delivery outside the UAE.
        BuyerCountryISO := Helper.GetCountryISO(TempSalesHeader."Bill-to Country/Region Code");
        ShipToCountryISO := Helper.GetCountryISO(TempSalesHeader."Ship-to Country/Region Code");
        IsExportDoc := ((BuyerCountryISO <> '') and (BuyerCountryISO <> 'AE')) or ((ShipToCountryISO <> '') and (ShipToCountryISO <> 'AE'));

        // Volume discount is the only credit note reason that needs no original invoice (IBR-055-AE).
        IsVolumeDiscount := IsCreditMemo and (TempSalesHeader."Reason Code" <> '') and (Helper.GetCreditNoteReason(TempSalesHeader."Reason Code") = 'VOLUME_DISCOUNT');

        // Generic buyer Peppol IDs 9900000098 / 9900000099 need no registration type or authority (PINT AE 1.0.5).
        UsesGenericBuyerID := false;
        if Customer.Get(TempSalesHeader."Bill-to Customer No.") then
            if Helper.GetBuyerPeppolID(Customer, BuyerCountryISO, Scheme, ParticipantID) then
                UsesGenericBuyerID := ParticipantID.EndsWith('9900000098') or ParticipantID.EndsWith('9900000099');

        ReportableLineCount := 0;
        AmountDue := 0;
        TempSalesLine.Reset();
        if TempSalesLine.FindSet() then
            repeat
                if Helper.IsReportableLine(TempSalesLine) then begin
                    ReportableLineCount += 1;
                    AmountDue += TempSalesLine."Amount Including VAT";
                    LineAmountTotal += TempSalesLine."Line Amount";
                    TaxCategory := Helper.GetTaxCategory(TempSalesLine);
                    case TaxCategory of
                        'S', 'Z':
                            TaxableLines += 1;
                        'E', 'O':
                            NonTaxableLines += 1;
                        else
                            UncategorisedLines += 1;
                    end;
                end;
            until TempSalesLine.Next() = 0;
        // Unposted lines may not have their VAT amounts calculated yet.
        if AmountDue = 0 then
            AmountDue := LineAmountTotal;

        // Out of scope: every line is E or O (IBR-122-AE; a 380/381 may not be only E/O, IBR-151-AE).
        // Undecided while any line has no category - the line check reports that instead.
        IsOutOfScopeDoc := (NonTaxableLines > 0) and (TaxableLines = 0) and (UncategorisedLines = 0);
    end;

    // =====================================================================================
    // Seller - Company Information
    // =====================================================================================

    local procedure CheckSeller(var Errors: List of [Text])
    var
        CompanyInformation: Record "Company Information";
        Scheme: Text;
        ParticipantID: Text;
        CountryISO: Code[10];
        Emirate: Text;
        RegistrationType: Code[20];
    begin
        if not CompanyInformation.Get() then begin
            Mandatory(Errors, SellerLbl, 'Company Information', 'IBG-04', 'Set up Company Information.');
            exit;
        end;
        SetContext(Database::"Company Information", CompanyInformation.SystemId);

        if Helper.TrimText(CompanyInformation.Name) = '' then
            Mandatory(Errors, SellerLbl, 'Name', 'IBT-027', 'Fill Name on Company Information.');

        // TRN is not required on out-of-scope documents (IBR-134-AE); its format is checked whenever it is filled.
        if Helper.TrimText(CompanyInformation."VAT Registration No.") = '' then begin
            if not IsOutOfScopeDoc then
                Mandatory(Errors, SellerLbl, 'VAT Registration No. (TRN)', 'IBT-031', 'Fill the 15-digit TRN on Company Information.');
        end else
            if not Helper.IsValidTRN(CompanyInformation."VAT Registration No.") then
                Invalid(Errors, SellerLbl, 'VAT Registration No. (TRN)', 'IBT-031', CompanyInformation."VAT Registration No.", 'a UAE TRN has exactly 15 digits.');

        // IBT-030 is sent to DPW as "0235-<TIN>" from the Peppol ID (checked below), not from Registration No.

        RegistrationType := Helper.GetSellerRegistrationType();
        if RegistrationType = '' then
            Mandatory(Errors, SellerLbl, 'Registration Type', 'BTAE-15', 'Choose it on Company Information > E-Invoicing (TL for a trade licence).')
        else
            if (RegistrationType = 'TL') and (Helper.TrimText(Helper.GetSellerAuthorityName()) = '') then
                Conditional(Errors, SellerLbl, 'Trade Lic. Iss. Authority', 'BTAE-12', 'the registration type is TL (trade licence)', 'Fill it on Company Information > E-Invoicing.');

        if Helper.TrimText(Helper.GetSellerPeppolIDValue()) = '' then
            if not Helper.GetPeppolID('', CompanyInformation."VAT Registration No.", Scheme, ParticipantID) then
                Mandatory(Errors, SellerLbl, 'Peppol ID', 'IBT-034', 'Fill Peppol ID on Company Information > E-Invoicing as 0235:<10-digit TIN>.');

        if Helper.TrimText(CompanyInformation.Address + CompanyInformation."Address 2") = '' then
            Mandatory(Errors, SellerLbl, 'Address', 'IBT-035', 'Fill Address on Company Information.');
        if Helper.TrimText(CompanyInformation.City) = '' then
            Mandatory(Errors, SellerLbl, 'City', 'IBT-037', 'Fill City on Company Information.');

        CountryISO := Helper.GetCountryISO(CompanyInformation."Country/Region Code");
        if CompanyInformation."Country/Region Code" = '' then
            Mandatory(Errors, SellerLbl, 'Country/Region Code', 'IBT-040', 'Set Country/Region Code = the UAE on Company Information.')
        else
            if CountryISO = '' then
                Invalid(Errors, SellerLbl, 'Country/Region Code', 'IBT-040', CompanyInformation."Country/Region Code", 'the country has no ISO Code on the Countries/Regions page.')
            else
                if CountryISO <> 'AE' then
                    Invalid(Errors, SellerLbl, 'Country/Region Code', 'IBT-040', CountryISO, 'the seller must be in the UAE (AE).');

        if CountryISO = 'AE' then begin
            Emirate := Helper.GetSellerEmirate();
            if Emirate = '' then
                Mandatory(Errors, SellerLbl, 'Emirate (County)', 'IBT-039', 'Choose the emirate in County on Company Information > E-Invoicing.')
            else
                if not Helper.IsValidEmirate(Emirate) then
                    Invalid(Errors, SellerLbl, 'Emirate (County)', 'IBT-039', Emirate, 'use AUH, DXB, SHJ, AJM, UAQ, RAK or FUJ.');
        end;

        if Helper.TrimText(CompanyInformation."Post Code") = '' then
            Optional(SellerLbl, 'Post Code', 'IBT-038', 'Fill Post Code on Company Information if you have one.');
        if (Helper.TrimText(CompanyInformation."Phone No.") = '') and (Helper.TrimText(CompanyInformation."E-Mail") = '') then
            Optional(SellerLbl, 'Contact phone / e-mail', 'IBT-042/043', 'Fill Phone No. or E-Mail on Company Information so the buyer can reach you.');
    end;

    // =====================================================================================
    // Buyer - Customer / document bill-to
    // =====================================================================================

    local procedure CheckBuyer(var TempSalesHeader: Record "Sales Header" temporary; var Errors: List of [Text])
    var
        Customer: Record Customer;
        CompanyInformation: Record "Company Information";
        Scheme: Text;
        ParticipantID: Text;
        Subject: Text;
        Emirate: Text;
        HasValidTRN: Boolean;
    begin
        SetContext(DocumentTableNo, DocumentSystemId);
        Subject := StrSubstNo(BuyerLbl, TempSalesHeader."Bill-to Customer No.");
        if not Customer.Get(TempSalesHeader."Bill-to Customer No.") then begin
            Mandatory(Errors, Subject, 'Bill-to Customer No.', 'IBG-07', 'Choose an existing customer on the document.');
            exit;
        end;

        // Name and address come from the document's Bill-to fields.
        if Helper.TrimText(TempSalesHeader."Bill-to Name") = '' then
            Mandatory(Errors, Subject, 'Bill-to Name', 'IBT-044', 'Fill Name on the customer card, or Bill-to Name on the document.');
        if Helper.TrimText(TempSalesHeader."Bill-to Address" + TempSalesHeader."Bill-to Address 2") = '' then
            Mandatory(Errors, Subject, 'Bill-to Address', 'IBT-050', 'Fill Address on the customer card, or Bill-to Address on the document.');
        if Helper.TrimText(TempSalesHeader."Bill-to City") = '' then
            Mandatory(Errors, Subject, 'Bill-to City', 'IBT-052', 'Fill City on the customer card, or Bill-to City on the document.');

        if TempSalesHeader."Bill-to Country/Region Code" = '' then
            Mandatory(Errors, Subject, 'Bill-to Country/Region Code', 'IBT-055', 'Fill Country/Region Code on the customer card.')
        else
            if BuyerCountryISO = '' then
                Invalid(Errors, Subject, 'Bill-to Country/Region Code', 'IBT-055', TempSalesHeader."Bill-to Country/Region Code", 'the country has no ISO Code on the Countries/Regions page.');

        // Emirate and TRN format apply to UAE buyers only.
        HasValidTRN := Helper.IsValidTRN(TempSalesHeader."VAT Registration No.");
        if BuyerCountryISO = 'AE' then begin
            Emirate := Helper.GetBuyerSubdivision(TempSalesHeader);
            if Emirate = '' then
                Conditional(Errors, Subject, 'Bill-to Emirate (County)', 'IBT-054', 'the buyer is in the UAE', 'Choose the emirate in Bill-to County on the customer card or the document.')
            else
                if not Helper.IsValidEmirate(Emirate) then
                    Invalid(Errors, Subject, 'Bill-to Emirate (County)', 'IBT-054', Emirate, 'use AUH, DXB, SHJ, AJM, UAQ, RAK or FUJ.');

            if (TempSalesHeader."VAT Registration No." <> '') and not HasValidTRN then
                Invalid(Errors, Subject, 'VAT Registration No. (TRN)', 'IBT-048', TempSalesHeader."VAT Registration No.", 'a UAE TRN has exactly 15 digits.');
        end;

        SetContext(Database::Customer, Customer.SystemId);
        // The TRN is sent as the beneficiary ID for a UAE free zone buyer.
        if Customer."I2I Free Zone Entity" and (BuyerCountryISO = 'AE') and not HasValidTRN then
            Conditional(Errors, Subject, 'VAT Registration No. (TRN)', 'IBT-048', 'the customer is a Free Zone Entity (the TRN is sent as the beneficiary ID)', 'Fill the 15-digit TRN on the customer card.');

        // Buyer Peppol ID: the customer's own, otherwise the company's Domestic / Exports Peppol ID.
        if not Helper.GetBuyerPeppolID(Customer, BuyerCountryISO, Scheme, ParticipantID) then
            if Customer."I2I Peppol ID available" then
                Conditional(Errors, Subject, 'Peppol ID', 'IBT-049', '"Peppol ID available" is ticked on the customer card', 'Fill Peppol ID on the customer card as 0235:<10-digit TIN>, or untick "Peppol ID available".')
            else begin
                if CompanyInformation.Get() then
                    SetContext(Database::"Company Information", CompanyInformation.SystemId);
                if ReportOnce('PEPPOL|' + Format(BuyerCountryISO = 'AE')) then
                    if BuyerCountryISO = 'AE' then
                        Conditional(Errors, CompanyInformationLbl, 'Domestic Peppol ID', 'IBT-049', StrSubstNo(DomesticPeppolConditionLbl, Customer."No."), 'Fill Domestic Peppol ID on Company Information > E-Invoicing.')
                    else
                        Conditional(Errors, CompanyInformationLbl, 'Exports Peppol ID', 'IBT-049', StrSubstNo(ExportPeppolConditionLbl, Customer."No."), 'Fill Exports Peppol ID on Company Information > E-Invoicing.');
                SetContext(Database::Customer, Customer.SystemId);
            end;

        // IBT-047 is sent to DPW as "0235-<TIN>" from the customer's own Peppol ID; not needed with the generic
        // Domestic / Exports Peppol IDs (IBR-149-AE). Registration Number on the customer card is no longer used.

        // Not needed for buyers on the generic Peppol IDs (PINT AE 1.0.5, IBR-183-AE / IBR-101-AE).
        if not UsesGenericBuyerID then
            if Customer."I2I Registration Type" = '' then
                Mandatory(Errors, Subject, 'Registration Type', 'BTAE-16', 'Choose Registration Type on the customer card (TL for a trade licence).')
            else
                if (Customer."I2I Registration Type" = 'TL') and (Helper.TrimText(Customer."I2I Trade Lic. Iss. Authority") = '') then
                    Conditional(Errors, Subject, 'Trade Licence Issuing Authority', 'BTAE-11', 'the registration type is TL (trade licence)', 'Fill it on the customer card.');

        if (BuyerCountryISO = 'AE') and (not IsOutOfScopeDoc) and (TempSalesHeader."VAT Registration No." = '') and not Customer."I2I Free Zone Entity" then
            Optional(Subject, 'VAT Registration No. (TRN)', 'IBT-048', 'Required if this customer is VAT-registered - fill it on the customer card. Leave blank for unregistered buyers.');
    end;

    // =====================================================================================
    // Delivery - ship-to emirate for UAE addresses (domestic and export); full address for exports (IBR-152-AE)
    // =====================================================================================

    local procedure CheckDelivery(var TempSalesHeader: Record "Sales Header" temporary; var Errors: List of [Text])
    var
        ShipToCountryISO: Code[10];
        Emirate: Text;
    begin
        SetContext(DocumentTableNo, DocumentSystemId);

        // The delivery address is the Ship-to address, or the Bill-to address when no Ship-to address is filled
        // (same rule as the JSON builder). The Bill-to address is already checked in CheckBuyer.
        if Helper.TrimText(TempSalesHeader."Ship-to Address" + TempSalesHeader."Ship-to Address 2" + TempSalesHeader."Ship-to City") = '' then
            exit;

        // Domestic: the ship-to block is sent too, and its subdivision (IBT-079) must be the emirate (County).
        if not IsExportDoc then begin
            if Helper.GetShipToCountryISO(TempSalesHeader) = 'AE' then begin
                Emirate := Helper.GetShipToSubdivision(TempSalesHeader);
                if Emirate = '' then
                    Conditional(Errors, DocumentLbl, 'Ship-to Emirate (County)', 'IBT-079', 'the ship-to address is in the UAE', 'Choose the emirate in Ship-to County on the document, the Ship-to Address or the customer card.')
                else
                    if not Helper.IsValidEmirate(Emirate) then
                        Invalid(Errors, DocumentLbl, 'Ship-to Emirate (County)', 'IBT-079', Emirate, 'use AUH, DXB, SHJ, AJM, UAQ, RAK or FUJ.');
            end;
            exit;
        end;

        if Helper.TrimText(TempSalesHeader."Ship-to Address" + TempSalesHeader."Ship-to Address 2") = '' then
            Conditional(Errors, DocumentLbl, 'Ship-to Address', 'IBT-075', 'this is an export', 'Fill the Ship-to address on the document.');
        if Helper.TrimText(TempSalesHeader."Ship-to City") = '' then
            Conditional(Errors, DocumentLbl, 'Ship-to City', 'IBT-077', 'this is an export', 'Fill Ship-to City on the document.');
        if TempSalesHeader."Ship-to Country/Region Code" = '' then begin
            Conditional(Errors, DocumentLbl, 'Ship-to Country/Region Code', 'IBT-080', 'this is an export', 'Fill Ship-to Country/Region Code on the document.');
            exit;
        end;

        ShipToCountryISO := Helper.GetCountryISO(TempSalesHeader."Ship-to Country/Region Code");
        if ShipToCountryISO = 'AE' then begin
            Emirate := Helper.GetShipToSubdivision(TempSalesHeader);
            if Emirate = '' then
                Conditional(Errors, DocumentLbl, 'Ship-to Emirate (County)', 'IBT-079', 'this is an export (IBR-152-AE)', 'Choose the emirate in Ship-to County on the document.')
            else
                if not Helper.IsValidEmirate(Emirate) then
                    Invalid(Errors, DocumentLbl, 'Ship-to Emirate (County)', 'IBT-079', Emirate, 'use AUH, DXB, SHJ, AJM, UAQ, RAK or FUJ.');
        end;
    end;

    // =====================================================================================
    // Currency
    // =====================================================================================

    local procedure CheckCurrency(var TempSalesHeader: Record "Sales Header" temporary; var Errors: List of [Text])
    var
        Currency: Record Currency;
        Rate: Decimal;
    begin
        SetContext(DocumentTableNo, DocumentSystemId);
        if TempSalesHeader."Currency Code" <> '' then begin
            // A missing currency or ISO code stops here - the AED-rate check below would only repeat it.
            if not Currency.Get(TempSalesHeader."Currency Code") then begin
                Invalid(Errors, DocumentLbl, 'Currency Code', 'IBT-005', TempSalesHeader."Currency Code", 'the currency does not exist.');
                exit;
            end;
            SetContext(Database::Currency, Currency.SystemId);
            if Currency."ISO Code" = '' then begin
                Mandatory(Errors, DocumentLbl, StrSubstNo(CurrencyISOCodeLbl, TempSalesHeader."Currency Code"), 'IBT-005', 'Fill ISO Code on the Currencies page.');
                exit;
            end;
            SetContext(DocumentTableNo, DocumentSystemId);
            if TempSalesHeader."Currency Factor" = 0 then begin
                Conditional(Errors, DocumentLbl, 'Currency Factor', 'BTAE-04', 'the document is in a foreign currency', 'Check the exchange rates of the currency for the posting date.');
                exit;
            end;
        end;

        if Helper.GetDocumentCurrencyISO(TempSalesHeader."Currency Code") <> Helper.GetTaxCurrencyISO() then
            if not Helper.TryGetAEDRate(TempSalesHeader."Currency Code", TempSalesHeader."Currency Factor", TempSalesHeader."Posting Date", Rate) then begin
                if Currency.Get(Helper.GetTaxCurrencyCode()) then
                    SetContext(Database::Currency, Currency.SystemId);
                Conditional(Errors, DocumentLbl, StrSubstNo(ExchangeRateLbl, Helper.GetTaxCurrencyCode(), TempSalesHeader."Posting Date"), 'BTAE-04 / IBT-006',
                    'the document is not in AED, so AED amounts must be reported', 'Add an AED rate in Currency Exchange Rates with a Starting Date on or before the posting date.');
                SetContext(DocumentTableNo, DocumentSystemId);
            end;
    end;

    // =====================================================================================
    // Tax invoice payment data
    // =====================================================================================

    local procedure CheckPayment(var TempSalesHeader: Record "Sales Header" temporary; var Errors: List of [Text])
    var
        PaymentMethod: Record "Payment Method";
        BankAccount: Record "Bank Account";
        CompanyInformation: Record "Company Information";
        PaymentMeansCode: Text;
        IBAN: Text;
    begin
        SetContext(DocumentTableNo, DocumentSystemId);

        // Due date and payment means are only required when something is payable (IBR-127-AE / IBR-191-AE).
        if AmountDue <= 0 then
            exit;

        if TempSalesHeader."Due Date" = 0D then
            Mandatory(Errors, DocumentLbl, 'Due Date', 'IBT-009', 'Set Payment Terms Code on the document (or customer) so the Due Date is calculated.');

        if TempSalesHeader."Payment Method Code" = '' then begin
            Mandatory(Errors, DocumentLbl, 'Payment Method Code', 'IBT-081', 'Choose a Payment Method on the document, or set a default on the customer card.');
            exit;
        end;

        PaymentMeansCode := Helper.GetPaymentMeansCode(TempSalesHeader."Payment Method Code");
        if PaymentMeansCode = '' then begin
            if PaymentMethod.Get(TempSalesHeader."Payment Method Code") then
                SetContext(Database::"Payment Method", PaymentMethod.SystemId);
            Mandatory(Errors, StrSubstNo(PaymentMethodLbl, TempSalesHeader."Payment Method Code"), 'Payment Means Code', 'IBT-081', 'Choose the Payment Means Code on the Payment Methods page (30 = credit transfer).');
            SetContext(DocumentTableNo, DocumentSystemId);
            exit;
        end;

        // The payee IBAN is only needed for credit transfer (IBR-192-AE).
        if PaymentMeansCode <> 'CREDIT_TRANSFER' then
            exit;
        if TempSalesHeader."Company Bank Account Code" <> '' then begin
            if not BankAccount.Get(TempSalesHeader."Company Bank Account Code") then begin
                Invalid(Errors, DocumentLbl, 'Company Bank Account Code', 'IBT-084', TempSalesHeader."Company Bank Account Code", 'the bank account does not exist.');
                exit;
            end;
            IBAN := BankAccount.IBAN;
            SetContext(Database::"Bank Account", BankAccount.SystemId);
        end else
            if CompanyInformation.Get() then begin
                IBAN := CompanyInformation.IBAN;
                SetContext(Database::"Company Information", CompanyInformation.SystemId);
            end;
        if Helper.TrimText(IBAN) = '' then
            Conditional(Errors, DocumentLbl, 'Payee IBAN', 'IBT-084', 'the payment means is credit transfer', 'Fill IBAN on the Company Bank Account used on the document, or on Company Information.');
        SetContext(DocumentTableNo, DocumentSystemId);
    end;

    // =====================================================================================
    // Credit note data
    // =====================================================================================

    local procedure CheckCreditMemo(var TempSalesHeader: Record "Sales Header" temporary; var Errors: List of [Text])
    var
        ReasonCode: Record "Reason Code";
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        SetContext(DocumentTableNo, DocumentSystemId);
        if TempSalesHeader."Reason Code" = '' then
            Mandatory(Errors, DocumentLbl, 'Reason Code', 'BTAE-03', 'Choose a Reason Code on the credit memo.')
        else
            if Helper.GetCreditNoteReason(TempSalesHeader."Reason Code") = '' then begin
                if ReasonCode.Get(TempSalesHeader."Reason Code") then
                    SetContext(Database::"Reason Code", ReasonCode.SystemId);
                Mandatory(Errors, StrSubstNo(ReasonCodeLbl, TempSalesHeader."Reason Code"), 'Credit Note Reason', 'BTAE-03', 'Choose the Credit Note Reason on the Reason Codes page.');
                SetContext(DocumentTableNo, DocumentSystemId);
            end;

        // The original invoice may be omitted only for a volume discount (IBR-055-AE); when given, it is always checked.
        if TempSalesHeader."Applies-to Doc. No." = '' then begin
            if not IsVolumeDiscount then
                Conditional(Errors, DocumentLbl, 'Applies-to Doc. No. (original invoice)', 'IBT-025', 'a credit note must reference the invoice it corrects (only a volume discount may omit it)', 'Set Applies-to Doc. Type = Invoice and choose the posted invoice.');
        end else
            if TempSalesHeader."Applies-to Doc. Type" <> TempSalesHeader."Applies-to Doc. Type"::Invoice then
                Invalid(Errors, DocumentLbl, 'Applies-to Doc. Type', 'IBT-025', Format(TempSalesHeader."Applies-to Doc. Type"), 'it must be Invoice.')
            else
                if not SalesInvoiceHeader.Get(TempSalesHeader."Applies-to Doc. No.") then
                    Invalid(Errors, DocumentLbl, 'Applies-to Doc. No.', 'IBT-025', TempSalesHeader."Applies-to Doc. No.", 'no posted sales invoice has this number.')
                else
                    if SalesInvoiceHeader."Bill-to Customer No." <> TempSalesHeader."Bill-to Customer No." then
                        Invalid(Errors, DocumentLbl, 'Applies-to Doc. No.', 'IBT-025', TempSalesHeader."Applies-to Doc. No.", 'the invoice belongs to another customer.');
    end;

    // =====================================================================================
    // Invoicing period (continuous supply / summary) - checked only once the user starts filling it
    // =====================================================================================

    local procedure CheckPeriod(var TempSalesHeader: Record "Sales Header" temporary; var Errors: List of [Text])
    begin
        if (TempSalesHeader."I2I Invoice Period Start Date" = 0D) and (TempSalesHeader."I2I Invoice Period End Date" = 0D) and
           (TempSalesHeader."I2I Billing Frequency" = '')
        then
            exit;

        SetContext(DocumentTableNo, DocumentSystemId);
        if (TempSalesHeader."I2I Invoice Period Start Date" = 0D) and (TempSalesHeader."I2I Invoice Period End Date" <> 0D) then
            Conditional(Errors, DocumentLbl, 'Invoice Period Start Date', 'IBT-073', 'an Invoice Period End Date is filled', 'Fill both dates or neither.');
        if (TempSalesHeader."I2I Invoice Period Start Date" <> 0D) and (TempSalesHeader."I2I Invoice Period End Date" = 0D) then
            Conditional(Errors, DocumentLbl, 'Invoice Period End Date', 'IBT-074', 'an Invoice Period Start Date is filled', 'Fill both dates or neither.');
        if (TempSalesHeader."I2I Invoice Period Start Date" <> 0D) and (TempSalesHeader."I2I Invoice Period End Date" <> 0D) and
           (TempSalesHeader."I2I Invoice Period End Date" < TempSalesHeader."I2I Invoice Period Start Date")
        then
            Invalid(Errors, DocumentLbl, 'Invoice Period End Date', 'IBT-074', Format(TempSalesHeader."I2I Invoice Period End Date"), 'it is before the start date.');

        if TempSalesHeader."I2I Billing Frequency" <> '' then
            if Helper.GetBillingFrequency(TempSalesHeader."I2I Billing Frequency") = '' then
                Invalid(Errors, DocumentLbl, 'Billing Frequency', 'IBT-008', TempSalesHeader."I2I Billing Frequency", 'use (as code or name) DAILY, WEEKLY, ONCE_IN_15_DAYS, MONTHLY, ONCE_IN_45_DAYS, ONCE_IN_60_DAYS, QUARTERLY, HALF_YEARLY, YEARLY or OTHERS.');
    end;

    // =====================================================================================
    // Lines
    // =====================================================================================

    local procedure CheckLine(var TempSalesLine: Record "Sales Line" temporary; var Errors: List of [Text])
    var
        VATPostingSetup: Record "VAT Posting Setup";
        UnitOfMeasure: Record "Unit of Measure";
        Setup: Record "I2I E-Invoice Setup";
        Item: Record Item;
        TaxCategory: Code[10];
        Subject: Text;
        SetupKey: Text;
        FirstLine: Text;
    begin
        CurrentLineNo := TempSalesLine."Line No.";
        SetLineContext(TempSalesLine);
        Subject := StrSubstNo(LineLbl, TempSalesLine."Line No.");
        FirstLine := StrSubstNo(FirstLineLbl, TempSalesLine."Line No.");

        if not Helper.IsSupportedLineType(TempSalesLine) then begin
            NotSupported(Errors, Subject, StrSubstNo(LineTypeNotSupportedLbl, TempSalesLine.Type));
            exit;
        end;

        if Helper.TrimText(TempSalesLine.Description) = '' then
            Mandatory(Errors, Subject, 'Description (item name)', 'IBT-153', 'Fill Description on the line.');

        // Unit code: G/L Account lines use the Default Unit Code on E-Invoice Setup; other lines use their unit's
        // International Standard Code (the setup default when that is blank).
        if Helper.GetLineUnitCode(TempSalesLine) = '' then
            if TempSalesLine.Type = TempSalesLine.Type::"G/L Account" then begin
                if ReportOnce('UOM|DEFAULT') then begin
                    if Setup.Get() then
                        SetContext(Database::"I2I E-Invoice Setup", Setup.SystemId);
                    Mandatory(Errors, EInvoiceSetupLbl + FirstLine, 'Default Unit Code', 'IBT-130', 'G/L Account lines use it. Set it to C62 on E-Invoice Setup.');
                    SetLineContext(TempSalesLine);
                end;
            end else
                if TempSalesLine."Unit of Measure Code" = '' then
                    Mandatory(Errors, Subject, 'Unit of Measure Code', 'IBT-130', 'Fill Unit of Measure Code on the line.')
                else
                    if ReportOnce('UOM|' + TempSalesLine."Unit of Measure Code") then begin
                        if UnitOfMeasure.Get(TempSalesLine."Unit of Measure Code") then
                            SetContext(Database::"Unit of Measure", UnitOfMeasure.SystemId);
                        Mandatory(Errors, StrSubstNo(UnitOfMeasureLbl, TempSalesLine."Unit of Measure Code") + FirstLine, 'International Standard Code', 'IBT-130', 'Fill it on the Units of Measure page, or set Default Unit Code (C62) on E-Invoice Setup.');
                        SetLineContext(TempSalesLine);
                    end;

        if TempSalesLine."Inv. Discount Amount" <> 0 then
            if ReportOnce('INVDISC') then begin
                SetContext(DocumentTableNo, DocumentSystemId);
                NotSupported(Errors, DocumentLbl, 'invoice discounts are not supported (document-level allowances are not sent). Remove the invoice discount or use line discounts.');
                SetLineContext(TempSalesLine);
            end;

        // VAT setup problems are reported once per setup combination.
        SetupKey := StrSubstNo(VATPostingSetupLbl, TempSalesLine."VAT Bus. Posting Group", TempSalesLine."VAT Prod. Posting Group");
        if not VATPostingSetup.Get(TempSalesLine."VAT Bus. Posting Group", TempSalesLine."VAT Prod. Posting Group") then begin
            if ReportOnce('VAT|' + SetupKey) then
                Mandatory(Errors, SetupKey + FirstLine, 'Setup record', 'IBT-151', 'Create this VAT Posting Setup with a Tax Category.');
        end else begin
            SetContext(Database::"VAT Posting Setup", VATPostingSetup.SystemId);
            TaxCategory := Helper.GetTaxCategory(TempSalesLine);
            if TaxCategory = '' then begin
                if ReportOnce('VAT|' + SetupKey) then
                    Mandatory(Errors, SetupKey + FirstLine, 'Tax Category', 'IBT-151', 'Fill Tax Category: S (standard), Z (zero-rated), E (exempt) or O (out of scope).');
            end else
                if not (TaxCategory in ['S', 'Z', 'E', 'O']) then begin
                    if ReportOnce('VAT|' + SetupKey) then
                        Invalid(Errors, SetupKey + FirstLine, 'Tax Category', 'IBT-151', TaxCategory, 'Aditum supports S, Z, E and O only.');
                end else
                    CheckLineTaxCategory(TempSalesLine, TaxCategory, SetupKey, Subject, FirstLine, Errors);
        end;
        SetLineContext(TempSalesLine);

        if Helper.IsGoodsLine(TempSalesLine) and (Helper.GetHSCode(TempSalesLine) = '') then
            if ReportOnce('HS|' + TempSalesLine."No.") then begin
                if Item.Get(TempSalesLine."No.") then
                    SetContext(Database::Item, Item.SystemId);
                Conditional(Errors, StrSubstNo(ItemLbl, TempSalesLine."No.") + FirstLine, 'Tariff No. (HS code)', 'IBT-158', 'the item is goods (Type = Inventory)', 'Fill Tariff No. on the item card.');
                SetLineContext(TempSalesLine);
            end;

    end;

    local procedure CheckLineTaxCategory(var TempSalesLine: Record "Sales Line" temporary; TaxCategory: Code[10]; SetupKey: Text; Subject: Text; FirstLine: Text; var Errors: List of [Text])
    var
        ClauseCode: Text;
        ClauseText: Text;
    begin
        // The rate follows the setup, so a wrong rate is reported once per setup combination.
        case TaxCategory of
            'S':
                // UAE standard rate is exactly 5 % (IBR-190-AE).
                if TempSalesLine."VAT %" <> 5 then
                    if ReportOnce('RATE|' + SetupKey) then
                        Invalid(Errors, SetupKey + FirstLine, 'VAT %', 'IBT-152', Format(TempSalesLine."VAT %"), 'Tax Category S must use 5 %.');
            'Z', 'E', 'O':
                if TempSalesLine."VAT %" <> 0 then
                    if ReportOnce('RATE|' + SetupKey) then
                        Invalid(Errors, SetupKey + FirstLine, 'VAT %', 'IBT-152', Format(TempSalesLine."VAT %"), StrSubstNo(ZeroRateRuleLbl, TaxCategory));
        end;

        // Exemption reason applies to exempt lines only (IBR-167-AE).
        if TaxCategory = 'E' then begin
            Helper.GetVATClause(TempSalesLine, ClauseCode, ClauseText);
            if ClauseText = '' then begin
                if ReportOnce('CLAUSE|' + SetupKey) then
                    Conditional(Errors, SetupKey + FirstLine, 'VAT Clause (exemption reason text)', 'IBT-185', 'the Tax Category is E (exempt)', 'Assign a VAT Clause with a Description to this VAT Posting Setup.');
            end else
                // ASP sends the VAT Clause Code itself as the VATEX code (IBT-186), so no extra code is needed.
                if Helper.GetVATExemptionCode(TempSalesLine) = '' then
                    if ReportOnce('CLAUSE|' + SetupKey) then
                        Conditional(Errors, SetupKey + FirstLine, 'VAT Clause Code (VATEX code)', 'IBT-186', 'the Tax Category is E (exempt)', 'Assign a VAT Clause whose Code is the VATEX code to this VAT Posting Setup.');
        end;

        // A standard-rated line on an export is usually a VAT setup mistake - heads-up only.
        if IsExportDoc and (TaxCategory = 'S') then
            if ReportOnce('EXPORT-S|' + SetupKey) then
                Optional(Subject, 'Tax Category S on an export', 'IBT-151', StrSubstNo(ExportStandardRateHintLbl, SetupKey));
    end;

    // =====================================================================================
    // Message helpers
    // =====================================================================================

    local procedure Mandatory(var Errors: List of [Text]; Subject: Text; FieldName: Text; PintId: Text; HowToFix: Text)
    begin
        AddError(Errors, StrSubstNo(MandatoryErr, Subject, FieldName, PintId, HowToFix));
    end;

    local procedure Conditional(var Errors: List of [Text]; Subject: Text; FieldName: Text; PintId: Text; Condition: Text; HowToFix: Text)
    begin
        AddError(Errors, StrSubstNo(ConditionalErr, Subject, FieldName, PintId, Condition, HowToFix));
    end;

    local procedure Invalid(var Errors: List of [Text]; Subject: Text; FieldName: Text; PintId: Text; Value: Text; Rule: Text)
    begin
        AddError(Errors, StrSubstNo(InvalidValueErr, Subject, FieldName, PintId, Value, Rule));
    end;

    local procedure NotSupported(var Errors: List of [Text]; Subject: Text; Explanation: Text)
    begin
        AddError(Errors, StrSubstNo(NotSupportedErr, Subject, Explanation));
    end;

    local procedure Optional(Subject: Text; FieldName: Text; PintId: Text; Hint: Text)
    begin
        if not CollectWarnings then
            exit;
        Warnings.Add(StrSubstNo(OptionalWarn, Subject, FieldName, PintId, Hint));
        WarningLineNos.Add(CurrentLineNo);
        WarningTableNos.Add(ContextTableNo);
        WarningSystemIds.Add(ContextSystemId);
    end;

    local procedure AddError(var Errors: List of [Text]; ErrorText: Text)
    begin
        Errors.Add(ErrorText);
        ErrorLineNos.Add(CurrentLineNo);
        ErrorTableNos.Add(ContextTableNo);
        ErrorSystemIds.Add(ContextSystemId);
    end;

    // True the first time a key is seen in this run.
    local procedure ReportOnce(KeyText: Text): Boolean
    begin
        if ReportedKeys.Contains(KeyText) then
            exit(false);
        ReportedKeys.Add(KeyText);
        exit(true);
    end;

    local procedure ExportAware(DomesticHint: Text; ExportHint: Text): Text
    begin
        if IsExportDoc then
            exit(ExportHint);
        exit(DomesticHint);
    end;

    // =====================================================================================
    // Context tracking
    // =====================================================================================

    local procedure ResetTracking(WithWarnings: Boolean)
    begin
        Clear(ErrorLineNos);
        Clear(ErrorTableNos);
        Clear(ErrorSystemIds);
        Clear(Warnings);
        Clear(WarningLineNos);
        Clear(WarningTableNos);
        Clear(WarningSystemIds);
        Clear(ReportedKeys);
        CollectWarnings := WithWarnings;
        CurrentLineNo := 0;
        ContextTableNo := 0;
        Clear(ContextSystemId);
        DocumentTableNo := 0;
        Clear(DocumentSystemId);
        IsCreditMemoDoc := false;
        IsExportDoc := false;
        IsOutOfScopeDoc := false;
        IsVolumeDiscount := false;
        UsesGenericBuyerID := false;
        BuyerCountryISO := '';
        AmountDue := 0;
        ReportableLineCount := 0;
    end;

    local procedure SetContext(TableNo: Integer; SystemId: Guid)
    begin
        ContextTableNo := TableNo;
        ContextSystemId := SystemId;
    end;

    local procedure SetDocumentContext(TableNo: Integer; SystemId: Guid)
    begin
        DocumentTableNo := TableNo;
        DocumentSystemId := SystemId;
        SetContext(TableNo, SystemId);
    end;

    // Points the context at the real (posted or unposted) line the temporary line was copied from.
    local procedure SetLineContext(var TempSalesLine: Record "Sales Line" temporary)
    var
        SalesInvoiceLine: Record "Sales Invoice Line";
        SalesCrMemoLine: Record "Sales Cr.Memo Line";
        SalesLine: Record "Sales Line";
    begin
        case DocumentTableNo of
            Database::"Sales Invoice Header":
                if SalesInvoiceLine.Get(TempSalesLine."Document No.", TempSalesLine."Line No.") then
                    SetContext(Database::"Sales Invoice Line", SalesInvoiceLine.SystemId);
            Database::"Sales Cr.Memo Header":
                if SalesCrMemoLine.Get(TempSalesLine."Document No.", TempSalesLine."Line No.") then
                    SetContext(Database::"Sales Cr.Memo Line", SalesCrMemoLine.SystemId);
            Database::"Sales Header":
                if SalesLine.Get(TempSalesLine."Document Type", TempSalesLine."Document No.", TempSalesLine."Line No.") then
                    SetContext(Database::"Sales Line", SalesLine.SystemId);
        end;
    end;
}
