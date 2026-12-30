codeunit 50200 "I2I E-Inv. JSON Builder"
{
    // Builds the requests for the DPW / ASP Tax Global E-Invoicing enriched API:
    //   - the Save Documents payload (POST /enriched/v0.1/document/save) in the DPW document import format
    //     (Postman "2. Save Document - Import"): { "data": [ { flat header, billFrom* / billTo* / shipTo*,
    //     paymentDetails, documentReferenceDetails, items: [ ... ] } ] };
    //   - the "criterias" body (primary key of a document) used by Generate, Delete, Response and Detail.
    // Unsupported document types return an empty string.

    var
        Helper: Codeunit "I2I E-Inv. Data Helper";
        SourceLineNos: List of [Integer];
        LastModifiers: Text;
        JSONValidationFailedErr: Label 'The e-invoice cannot be built. Fix the following:%1', Comment = '%1 = document validation errors';
        MissingAEDRateErr: Label 'No AED exchange rate is available for document %1.', Comment = '%1 = document no.';
        SupplyTypeSaleTxt: Label 'S', Locked = true;

    procedure BuildJSON(DocumentNo: Code[20]; DocumentType: Enum "Sales Document Type"): Text
    begin
        case DocumentType of
            DocumentType::"Credit Memo":
                exit(BuildCrMemoJSON(DocumentNo));
            DocumentType::Invoice:
                exit(BuildInvoiceJSON(DocumentNo));
            else
                exit('');
        end;
    end;

    procedure BuildInvoiceJSON(DocumentNo: Code[20]): Text
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        TempSalesHeader: Record "Sales Header" temporary;
        TempSalesLine: Record "Sales Line" temporary;
        Validator: Codeunit "I2I E-Invoice Validator";
        Errors: List of [Text];
    begin
        if not Validator.ValidateInvoice(DocumentNo, Errors) then
            Error(JSONValidationFailedErr, Validator.FormatValidationErrors(Errors));
        SalesInvoiceHeader.Get(DocumentNo);
        Helper.CopyPostedInvoice(SalesInvoiceHeader, TempSalesHeader, TempSalesLine);
        exit(BuildDocument(TempSalesHeader, TempSalesLine, false, SalesInvoiceHeader.SystemId, SalesInvoiceHeader.SystemCreatedAt));
    end;

    // Builds the payload without running the validator first (used by Revalidate to show what
    // would be sent even when there are errors). Raises an error if data is too incomplete to build.
    procedure BuildUnchecked(DocumentNo: Code[20]; DocumentType: Enum "Sales Document Type"): Text
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        SalesCrMemoHeader: Record "Sales Cr.Memo Header";
        TempSalesHeader: Record "Sales Header" temporary;
        TempSalesLine: Record "Sales Line" temporary;
    begin
        case DocumentType of
            DocumentType::Invoice:
                begin
                    SalesInvoiceHeader.Get(DocumentNo);
                    Helper.CopyPostedInvoice(SalesInvoiceHeader, TempSalesHeader, TempSalesLine);
                    exit(BuildDocument(TempSalesHeader, TempSalesLine, false, SalesInvoiceHeader.SystemId, SalesInvoiceHeader.SystemCreatedAt));
                end;
            DocumentType::"Credit Memo":
                begin
                    SalesCrMemoHeader.Get(DocumentNo);
                    Helper.CopyPostedCreditMemo(SalesCrMemoHeader, TempSalesHeader, TempSalesLine);
                    exit(BuildDocument(TempSalesHeader, TempSalesLine, true, SalesCrMemoHeader.SystemId, SalesCrMemoHeader.SystemCreatedAt));
                end;
        end;
        exit('');
    end;

    // BC line no. behind each documentItems[] entry of the last build, in order.
    procedure GetSourceLineNos(var LineNos: List of [Integer])
    begin
        LineNos := SourceLineNos;
    end;

    // UAE document modifiers (BTAE-02) of the last build: export, free_trade_zone, out_of_scope, continuous_supply.
    // Shown on the E-Invoice; how ASP expects them (transactionType or custom fields) is still to be confirmed.
    procedure GetModifiers(): Text
    begin
        exit(LastModifiers);
    end;

    // { "criterias": [ { country, entityTaxRegNo, entityTin, entityName, supplyType, documentType,
    //                    documentNumber, documentDate, billFromTaxRegNo } ] }
    // Used by Generate E-Invoice, Delete E-Invoice, E-Invoice Response and E-Invoice Detail.
    procedure BuildCriteriaJSON(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]): Text
    var
        CompanyInformation: Record "Company Information";
        Body: JsonObject;
        Criteria: JsonObject;
        Criterias: JsonArray;
        JSONText: Text;
    begin
        CompanyInformation.Get();
        Criteria.Add('country', GetEntityCountry());
        Criteria.Add('entityTaxRegNo', Helper.CleanTRN(CompanyInformation."VAT Registration No."));
        Criteria.Add('entityTin', GetEntityTIN());
        AddText(Criteria, 'entityName', CompanyInformation.Name);
        Criteria.Add('supplyType', SupplyTypeSaleTxt);
        Criteria.Add('documentType', GetASPDocumentType(DocumentType));
        Criteria.Add('documentNumber', DocumentNo);
        Criteria.Add('documentDate', DateTimeText(Helper.GetPostedDocumentDate(DocumentType, DocumentNo)));
        Criteria.Add('billFromTaxRegNo', Helper.CleanTRN(CompanyInformation."VAT Registration No."));
        Criterias.Add(Criteria);
        Body.Add('criterias', Criterias);
        Body.WriteTo(JSONText);
        exit(JSONText);
    end;

    // INV = invoice, CR = credit note (SBINV / SBCR = self-billed, not used for sales).
    procedure GetASPDocumentType(DocumentType: Enum "Sales Document Type"): Text
    begin
        if DocumentType = DocumentType::"Credit Memo" then
            exit('CR');
        exit('INV');
    end;

    // Entity TIN (10 characters): E-Invoice Setup "Entity TIN", otherwise the first 10 digits of the TRN.
    procedure GetEntityTIN(): Text
    var
        Setup: Record "I2I E-Invoice Setup";
        CompanyInformation: Record "Company Information";
    begin
        if Setup.Get() then
            if Helper.TrimText(Setup."I2I Entity TIN") <> '' then
                exit(Helper.TrimText(Setup."I2I Entity TIN"));
        CompanyInformation.Get();
        exit(CopyStr(Helper.CleanTRN(CompanyInformation."VAT Registration No."), 1, 10));
    end;

    procedure GetEntityCountry(): Text
    var
        CompanyInformation: Record "Company Information";
        CountryISO: Code[10];
    begin
        CompanyInformation.Get();
        CountryISO := Helper.GetCountryISO(CompanyInformation."Country/Region Code");
        if CountryISO = '' then
            exit('AE');
        exit(CountryISO);
    end;

    // DateTime(yyyy-MM-dd hh:mm:ss). Posted documents have no issue time, so 00:00:00 is used - the save
    // payload and every criteria use the same value, so the document key always matches.
    procedure DateTimeText(Value: Date): Text
    begin
        if Value = 0D then
            exit('');
        exit(Helper.DateText(Value) + ' 00:00:00');
    end;

    procedure BuildCrMemoJSON(DocumentNo: Code[20]): Text
    var
        SalesCrMemoHeader: Record "Sales Cr.Memo Header";
        TempSalesHeader: Record "Sales Header" temporary;
        TempSalesLine: Record "Sales Line" temporary;
        Validator: Codeunit "I2I E-Invoice Validator";
        Errors: List of [Text];
    begin
        if not Validator.ValidateCreditMemo(DocumentNo, Errors) then
            Error(JSONValidationFailedErr, Validator.FormatValidationErrors(Errors));
        SalesCrMemoHeader.Get(DocumentNo);
        Helper.CopyPostedCreditMemo(SalesCrMemoHeader, TempSalesHeader, TempSalesLine);
        exit(BuildDocument(TempSalesHeader, TempSalesLine, true, SalesCrMemoHeader.SystemId, SalesCrMemoHeader.SystemCreatedAt));
    end;

    local procedure BuildDocument(var TempSalesHeader: Record "Sales Header" temporary; var TempSalesLine: Record "Sales Line" temporary; IsCreditMemo: Boolean; DocumentSystemId: Guid; CreatedAt: DateTime): Text
    var
        Setup: Record "I2I E-Invoice Setup";
        Customer: Record Customer;
        CompanyInformation: Record "Company Information";
        PaymentTerms: Record "Payment Terms";
        Body: JsonObject;
        DataArray: JsonArray;
        Doc: JsonObject;
        Items: JsonArray;
        References: JsonArray;
        Reference: JsonObject;
        PaymentTermDetails: JsonArray;
        PaymentTerm: JsonObject;
        VatBreakdown: JsonArray;
        Modifiers: Text;
        TransactionTypeCode: Text;
        DocumentCurrencyISO: Code[10];
        TaxCurrencyISO: Code[10];
        BillingFrequency: Text;
        TransactionType: Text;
        JSONText: Text;
        AEDRate: Decimal;
        NeedsAED: Boolean;
        TotalNet: Decimal;
        TotalTax: Decimal;
        TotalGross: Decimal;
        PostingDate: Date;
    begin
        if not Setup.Get() then
            Clear(Setup);
        Clear(SourceLineNos);
        CompanyInformation.Get();
        Customer.Get(TempSalesHeader."Bill-to Customer No.");
        PostingDate := TempSalesHeader."Posting Date";

        DocumentCurrencyISO := Helper.GetDocumentCurrencyISO(TempSalesHeader."Currency Code");
        TaxCurrencyISO := Helper.GetTaxCurrencyISO();
        NeedsAED := DocumentCurrencyISO <> TaxCurrencyISO;
        if NeedsAED then
            if not Helper.TryGetAEDRate(TempSalesHeader."Currency Code", TempSalesHeader."Currency Factor", PostingDate, AEDRate) then
                Error(MissingAEDRateErr, TempSalesHeader."No.");

        // BTAE-02 modifiers (each rule matches the validator). Shown on the E-Invoice page.
        if IsExport(TempSalesHeader) then
            AppendModifier(Modifiers, 'export');
        if Customer."I2I Free Zone Entity" then
            AppendModifier(Modifiers, 'free_trade_zone');
        if IsOutOfScope(TempSalesLine) then
            AppendModifier(Modifiers, 'out_of_scope');
        BillingFrequency := Helper.GetBillingFrequency(TempSalesHeader."I2I Billing Frequency");
        if BillingFrequency <> '' then
            AppendModifier(Modifiers, 'continuous_supply');
        LastModifiers := Modifiers;

        // BTAE-02 invoice transaction type code from the document's Transaction Type (E-Invoicing Code on the
        // Transaction Types page, e.g. 00000000). Fallback when the document has none: the 8 flags built from the
        // document (1 free trade zone, 2 deemed supply, 3 margin scheme, 4 summary invoice, 5 continuous supply,
        // 6 agent billing, 7 e-commerce, 8 exports).
        TransactionTypeCode := GetTransactionTypeCode(TempSalesHeader."Transaction Type");
        if TransactionTypeCode = '' then
            TransactionTypeCode := Flag(Customer."I2I Free Zone Entity") + '0' + '0' + '0' + Flag(BillingFrequency <> '') + '0' + '0' + Flag(IsExport(TempSalesHeader));

        // ---------- Entity / document key (same values as BuildCriteriaJSON) ----------
        Doc.Add('country', GetEntityCountry());
        Doc.Add('entityTaxRegNo', Helper.CleanTRN(CompanyInformation."VAT Registration No."));
        Doc.Add('entityTin', GetEntityTIN());
        AddText(Doc, 'entityName', CompanyInformation.Name);
        Doc.Add('returnPeriod', Date2DMY(PostingDate, 2) * 10000 + Date2DMY(PostingDate, 3));    // MYYYY, e.g. 32025
        AddText(Doc, 'purpose', GetDocumentPurpose(Setup));
        Doc.Add('autoPushOrGenerate', GetAutoPushOrGenerate(Setup));
        Doc.Add('supplyType', SupplyTypeSaleTxt);
        if IsCreditMemo then begin
            Doc.Add('documentType', 'CR');
            Doc.Add('documentTypePurpose', '381');      // UNTDID 1001 credit note
        end else begin
            Doc.Add('documentType', 'INV');
            Doc.Add('documentTypePurpose', '380');      // UNTDID 1001 commercial invoice
        end;
        TransactionType := Helper.TrimText(Setup."I2I Transaction Type");
        if TransactionType = '' then
            TransactionType := 'NOR';
        Doc.Add('transactionType', TransactionType);
        Doc.Add('transactionTypeCode', TransactionTypeCode);
        Doc.Add('documentUuid', Helper.GuidText(DocumentSystemId));
        Doc.Add('documentNumber', TempSalesHeader."No.");
        Doc.Add('documentDate', DateTimeText(PostingDate));
        Doc.Add('documentCurrency', DocumentCurrencyISO);
        if NeedsAED then
            Doc.Add('exchangeRate', AEDRate);
        AddText(Doc, 'buyerDocumentRef', TempSalesHeader."Your Reference");
        AddText(Doc, 'purchaseOrderNumber', TempSalesHeader."External Document No.");
        if TempSalesHeader."I2I Invoice Period Start Date" <> 0D then begin
            Doc.Add('documentPeriodStartDate', Helper.DateText(TempSalesHeader."I2I Invoice Period Start Date"));
            Doc.Add('documentPeriodEndDate', Helper.DateText(TempSalesHeader."I2I Invoice Period End Date"));
        end;

        // Credit note: preceding invoice (IBT-025 / IBT-026) and reason (BTAE-03)
        if IsCreditMemo then begin
            Reference.Add('referenceNumber', TempSalesHeader."Applies-to Doc. No.");
            AddText(Reference, 'referenceDate', GetPrecedingInvoiceDateTime(TempSalesHeader."Applies-to Doc. No."));
            References.Add(Reference);
            Doc.Add('documentReferenceDetails', References);
            AddText(Doc, 'noteReason', TempSalesHeader."Reason Code");      // BTAE-03: the Reason Code itself (DL8.61.1.A - DL8.61.1.E, VD)
        end;

        // ---------- Parties (flat billFrom* / billTo* / ShipTo* attributes) ----------
        AddBillFrom(Doc, CompanyInformation);
        AddBillTo(Doc, TempSalesHeader, Customer);
        AddShipTo(Doc, TempSalesHeader);

        // ---------- Payment (invoices only, IBR-191-AE) ----------
        if not IsCreditMemo then begin
            if TempSalesHeader."Due Date" <> 0D then
                Doc.Add('paymentDueDate', Helper.DateText(TempSalesHeader."Due Date"));
            if TempSalesHeader."Payment Terms Code" <> '' then
                if PaymentTerms.Get(TempSalesHeader."Payment Terms Code") then
                    if Helper.TrimText(PaymentTerms.Description) <> '' then begin
                        PaymentTerm.Add('note', Helper.TrimText(PaymentTerms.Description));            // IBT-020
                        if TempSalesHeader."Due Date" <> 0D then
                            PaymentTerm.Add('dueDate', Helper.DateText(TempSalesHeader."Due Date"));
                        PaymentTermDetails.Add(PaymentTerm);
                        Doc.Add('paymentTermDetails', PaymentTermDetails);
                    end;
            Doc.Add('paymentDetails', BuildPaymentDetails(TempSalesHeader));
        end;
        if TempSalesHeader."Shipment Date" <> 0D then
            Doc.Add('deliveryDate', Helper.DateText(TempSalesHeader."Shipment Date"));

        // ---------- Items and totals ----------
        BuildItems(Items, TempSalesLine, TempSalesHeader."Prices Including VAT", NeedsAED, AEDRate, TotalNet, TotalTax, TotalGross);
        BuildVatBreakdown(VatBreakdown, TempSalesLine, NeedsAED, AEDRate);
        Doc.Add('vatCategoryWiseTotal', VatBreakdown);                                      // IBG-23 VAT breakdown
        Doc.Add('totalLineNetAmount', Amount2(TotalNet));                                   // IBT-106
        Doc.Add('invoiceTotalAmountWithoutTax', Amount2(TotalNet));                         // IBT-109 (no document allowances / charges)
        Doc.Add('invoiceTotalTaxAmount', Amount2(TotalTax));                                // IBT-110, required even when 0
        if NeedsAED then begin
            Doc.Add('totalTaxAmountInAccCurrency', Amount2(Helper.ToAED(TotalTax, AEDRate)));       // IBT-111, required even when 0
            Doc.Add('totalDocAmountInAccCurrency', Amount2(Helper.ToAED(TotalGross, AEDRate)));     // BTAE-20
        end else begin
            Doc.Add('totalTaxAmountInAccCurrency', Amount2(TotalTax));                              // IBT-111, required even when 0
            Doc.Add('totalDocAmountInAccCurrency', Amount2(TotalGross));
        end;
        Doc.Add('totalDocumentAmount', Amount2(TotalGross));
        Doc.Add('prepaidAmount', 0);
        Doc.Add('roundingAmount', 0);
        Doc.Add('paymentAmountDue', Amount2(TotalGross));
        AddText(Doc, 'custom1', Modifiers);                                                 // UAE modifiers, for reference
        Doc.Add('items', Items);

        DataArray.Add(Doc);
        Body.Add('data', DataArray);
        Body.WriteTo(JSONText);
        exit(JSONText);
    end;

    local procedure GetDocumentPurpose(Setup: Record "I2I E-Invoice Setup"): Text
    begin
        exit('PEDEL');
    end;

    // The payload always uses PEDEL, including when setup contains a legacy value.
    procedure GetAutoPushOrGenerate(Setup: Record "I2I E-Invoice Setup"): Text
    begin
        exit('PEDEL');
    end;

    local procedure AppendModifier(var Modifiers: Text; Modifier: Text)
    begin
        if Modifiers <> '' then
            Modifiers += ', ';
        Modifiers += Modifier;
    end;

    local procedure IsExport(var TempSalesHeader: Record "Sales Header" temporary): Boolean
    var
        BuyerCountryISO: Code[10];
        ShipToCountryISO: Code[10];
    begin
        BuyerCountryISO := Helper.GetCountryISO(TempSalesHeader."Bill-to Country/Region Code");
        ShipToCountryISO := Helper.GetCountryISO(TempSalesHeader."Ship-to Country/Region Code");
        exit(((BuyerCountryISO <> '') and (BuyerCountryISO <> 'AE')) or ((ShipToCountryISO <> '') and (ShipToCountryISO <> 'AE')));
    end;

    // Out of scope: at least one line, and every reportable line has Tax Category E or O.
    // A line without a category makes it undecided (false) - the validator reports that line.
    local procedure IsOutOfScope(var TempSalesLine: Record "Sales Line" temporary): Boolean
    var
        NonTaxableLines: Integer;
    begin
        TempSalesLine.Reset();
        if TempSalesLine.FindSet() then
            repeat
                if Helper.IsReportableLine(TempSalesLine) then
                    if Helper.GetTaxCategory(TempSalesLine) in ['E', 'O'] then
                        NonTaxableLines += 1
                    else
                        exit(false);
            until TempSalesLine.Next() = 0;
        exit(NonTaxableLines > 0);
    end;

    // Seller (IBT-027 .. IBT-043, BTAE-12, BTAE-15) as billFrom* attributes.
    local procedure AddBillFrom(var Doc: JsonObject; CompanyInformation: Record "Company Information")
    var
        Scheme: Text;
        ParticipantID: Text;
        RegistrationType: Code[20];
    begin
        Doc.Add('billFromTaxRegNo', Helper.CleanTRN(CompanyInformation."VAT Registration No."));
        // Peppol ID from Company Information (fallback: 0235 + first 10 digits of the TRN).
        // DPW: endpoint "0235:1234567890", legal registration no. "0235-1234567890" (VAL0315),
        // legal agency { agencyID = Registration Type (TL / EID / PAS / CD), agencyName = issuing authority } (VAL1256).
        if Helper.GetPeppolID(Helper.GetSellerPeppolIDValue(), CompanyInformation."VAT Registration No.", Scheme, ParticipantID) then begin
            Doc.Add('billFromLegalRegNo', Scheme + '-' + ParticipantID);                    // IBT-030
            RegistrationType := Helper.GetSellerRegistrationType();
            AddLegalAgency(Doc, 'billFromLegalAgency', RegistrationType, Helper.GetSellerAuthorityName());   // BTAE-15 / BTAE-12
        end;
        Doc.Add('billFromLegalName', CompanyInformation.Name);
        AddText(Doc, 'billFromTradeName', CompanyInformation."Name 2");
        if ParticipantID <> '' then
            Doc.Add('billFromEndpoint', Scheme + ':' + ParticipantID);                     // IBT-034 "scheme:id"
        AddAddress(Doc, 'billFrom', CompanyInformation.Address, CompanyInformation."Address 2", CompanyInformation.City,
            CompanyInformation."Post Code", Helper.GetSellerEmirate(), Helper.GetCountryISO(CompanyInformation."Country/Region Code"));
        AddText(Doc, 'billFromContactTelNumber', CleanPhone(CompanyInformation."Phone No."));     // digits, + and - only
        AddText(Doc, 'billFromContactEmailAddress', CompanyInformation."E-Mail");
    end;

    // Buyer (IBT-044 .. IBT-058, BTAE-11, BTAE-16) as billTo* attributes.
    local procedure AddBillTo(var Doc: JsonObject; var TempSalesHeader: Record "Sales Header" temporary; Customer: Record Customer)
    var
        Validator: Codeunit "I2I E-Invoice Validator";
        Scheme: Text;
        ParticipantID: Text;
        BuyerCountryISO: Code[10];
        HasEndpoint: Boolean;
    begin
        BuyerCountryISO := Helper.GetCountryISO(TempSalesHeader."Bill-to Country/Region Code");
        AddText(Doc, 'billToTaxRegNo', Validator.GetBuyerTRN(TempSalesHeader, BuyerCountryISO));  // IBT-048 only with a valid TRN
        // Endpoint: the customer's own Peppol ID when "Peppol ID available", otherwise Company Information
        // Domestic / Exports Peppol ID (predefined 0235:99000000xx endpoints, Data Helper).
        HasEndpoint := Helper.GetBuyerPeppolID(Customer, BuyerCountryISO, Scheme, ParticipantID);
        // Legal registration no. (IBT-047), identifier and legal agency only with the customer's own Peppol ID, as
        // "0235-1234567890". With a predefined endpoint (1XXXXXXXXX / 9XXXXXXXXX) IBT-047 is not required (IBR-149-AE).
        if HasEndpoint and Customer."I2I Peppol ID available" then begin
            Doc.Add('billToLegalRegNo', Scheme + '-' + ParticipantID);
            Doc.Add('billToIdentifier', Scheme + '-' + ParticipantID);
            AddLegalAgency(Doc, 'billToLegalAgency', Customer."I2I Registration Type", Customer."I2I Trade Lic. Iss. Authority");   // BTAE-16 / BTAE-11
        end else
            if Customer."I2I Free Zone Entity" then
                AddText(Doc, 'billToIdentifier', Helper.CleanTRN(TempSalesHeader."VAT Registration No."));   // beneficiary ID
        Doc.Add('billToLegalName', TempSalesHeader."Bill-to Name");
        AddText(Doc, 'billToTradeName', TempSalesHeader."Bill-to Name 2");
        if HasEndpoint then
            Doc.Add('billToEndpoint', Scheme + ':' + ParticipantID);                       // IBT-049
        AddAddress(Doc, 'billTo', TempSalesHeader."Bill-to Address", TempSalesHeader."Bill-to Address 2", TempSalesHeader."Bill-to City",
            TempSalesHeader."Bill-to Post Code", Helper.GetBuyerSubdivision(TempSalesHeader), BuyerCountryISO);
        AddText(Doc, 'billToContactName', TempSalesHeader."Bill-to Contact");
        AddText(Doc, 'billToContactTelNumber', CleanPhone(TempSalesHeader."Sell-to Phone No."));
        AddText(Doc, 'billToContactEmailAddress', TempSalesHeader."Sell-to E-Mail");
    end;

    // Deliver-to address (IBT-075 .. IBT-080, optional in PINT AE). Sent for domestic and export documents.
    // ShipToCountrySubdivision: UAE -> emirate (County); any other country -> Ship-to City (Data Helper).
    // A blank Ship-to Country/Region Code is a domestic address and is sent as the company's country.
    local procedure AddShipTo(var Doc: JsonObject; var TempSalesHeader: Record "Sales Header" temporary)
    begin
        if Helper.TrimText(TempSalesHeader."Ship-to Address" + TempSalesHeader."Ship-to Address 2" + TempSalesHeader."Ship-to City") = '' then
            exit;
        AddAddress(Doc, 'ShipTo', TempSalesHeader."Ship-to Address", TempSalesHeader."Ship-to Address 2", TempSalesHeader."Ship-to City",
            TempSalesHeader."Ship-to Post Code", Helper.GetShipToSubdivision(TempSalesHeader), Helper.GetShipToCountryISO(TempSalesHeader));
        AddText(Doc, 'ShipToIdentifier', TempSalesHeader."Ship-to Code");
        AddText(Doc, 'ShipToName', TempSalesHeader."Ship-to Name");
    end;

    local procedure BuildItems(var Items: JsonArray; var TempSalesLine: Record "Sales Line" temporary; PricesIncludingVAT: Boolean; NeedsAED: Boolean; AEDRate: Decimal; var TotalNet: Decimal; var TotalTax: Decimal; var TotalGross: Decimal)
    var
        Item: JsonObject;
        TaxCategory: Code[10];
        LineNo: Integer;
        LineTax: Decimal;
        GrossPrice: Decimal;
        DiscountPerUnit: Decimal;
        VATDivisor: Decimal;
    begin
        TempSalesLine.Reset();
        if TempSalesLine.FindSet() then
            repeat
                if Helper.IsReportableLine(TempSalesLine) then begin
                    Clear(Item);
                    LineNo += 1;
                    SourceLineNos.Add(TempSalesLine."Line No.");
                    TaxCategory := Helper.GetTaxCategory(TempSalesLine);
                    LineTax := TempSalesLine."Amount Including VAT" - TempSalesLine.Amount;

                    Item.Add('serialNumber', Format(LineNo));                                // IBT-126 (running number)
                    Item.Add('name', TempSalesLine.Description);                             // IBT-153
                    AddText(Item, 'description', Helper.TrimText(TempSalesLine.Description + ' ' + TempSalesLine."Description 2")); // IBT-154
                    if Helper.IsGoodsLine(TempSalesLine) then
                        Item.Add('isService', 'N')                                          // BTAE-13
                    else
                        Item.Add('isService', 'Y');
                    Item.Add('taxCategoryCode', TaxCategory);                                // IBT-151
                    // Exemption reason only for exempt / out-of-scope lines; zero-rated lines must not carry one (BR-Z-10).
                    if TaxCategory in ['E', 'O'] then
                        AddText(Item, 'taxExemptionReasonCode', Helper.GetVATExemptionCode(TempSalesLine)); // IBT-186
                    if not (TaxCategory in ['E', 'O']) then
                        Item.Add('taxRate', TempSalesLine."VAT %");                          // IBT-152 (no rate on exempt / out-of-scope lines)
                    Item.Add('invoicedQuantity', TempSalesLine.Quantity);                    // IBT-129
                    Item.Add('invoicedQuantityUnitCode', Helper.GetLineUnitCode(TempSalesLine)); // IBT-130

                    // IBT-146 / IBT-147 / IBT-148 - prices exclude VAT
                    VATDivisor := 1;
                    if PricesIncludingVAT then
                        VATDivisor := 1 + TempSalesLine."VAT %" / 100;
                    // DPW allows 2 decimals on prices / allowances (VAL0737).
                    GrossPrice := Round(TempSalesLine."Unit Price" / VATDivisor, 0.01);
                    DiscountPerUnit := 0;
                    if TempSalesLine.Quantity <> 0 then
                        DiscountPerUnit := Round(TempSalesLine."Line Discount Amount" / VATDivisor / TempSalesLine.Quantity, 0.01);
                    Item.Add('unitPrice', GrossPrice);
                    Item.Add('unitAllowanceAmount', DiscountPerUnit);
                    Item.Add('netUnitPrice', GrossPrice - DiscountPerUnit);
                    Item.Add('priceBaseQuantity', 1);

                    Item.Add('taxableAmount', Amount2(TempSalesLine.Amount));                // IBT-131
                    if not (TaxCategory in ['E', 'O']) then begin
                        Item.Add('taxAmount', Amount2(LineTax));
                        if NeedsAED then
                            Item.Add('taxAmountInAccCurrency', Amount2(Helper.ToAED(LineTax, AEDRate)))   // BTAE-08
                        else
                            Item.Add('taxAmountInAccCurrency', Amount2(LineTax));
                    end;
                    if NeedsAED then begin
                        Item.Add('lineAmountInAccCurrency', Amount2(Helper.ToAED(TempSalesLine."Amount Including VAT", AEDRate)));   // incl. VAT (DPW sample)
                    end else begin
                        Item.Add('lineAmountInAccCurrency', Amount2(TempSalesLine."Amount Including VAT"));
                    end;
                    AddText(Item, 'sellerIdentification', TempSalesLine."No.");               // IBT-155 seller item ID
                    Items.Add(Item);

                    TotalNet += TempSalesLine.Amount;
                    TotalTax += LineTax;
                    TotalGross += TempSalesLine."Amount Including VAT";
                end;
            until TempSalesLine.Next() = 0;
    end;

    // paymentDetails (invoices only): payment means (UNTDID 4461 code), remittance info, IBAN and SWIFT.
    local procedure BuildPaymentDetails(var TempSalesHeader: Record "Sales Header" temporary): JsonArray
    var
        BankAccount: Record "Bank Account";
        CompanyInformation: Record "Company Information";
        Payments: JsonArray;
        Payment: JsonObject;
        PaymentMode: Text;
        IBAN: Text;
        SWIFTCode: Text;
        RemittanceInfo: Text;
    begin
        PaymentMode := Helper.GetPaymentMeansNumber(TempSalesHeader."Payment Method Code");
        AddText(Payment, 'paymentMode', PaymentMode);                                     // IBT-081

        RemittanceInfo := Helper.TrimText(TempSalesHeader."I2I Remittance Reference");
        if RemittanceInfo = '' then
            RemittanceInfo := TempSalesHeader."No.";
        Payment.Add('paymentId', RemittanceInfo);                                         // IBT-083

        if TempSalesHeader."Company Bank Account Code" <> '' then begin
            BankAccount.Get(TempSalesHeader."Company Bank Account Code");
            IBAN := BankAccount.IBAN;
            SWIFTCode := BankAccount."SWIFT Code";
        end else begin
            CompanyInformation.Get();
            IBAN := CompanyInformation.IBAN;
            SWIFTCode := CompanyInformation."SWIFT Code";
        end;
        if PaymentMode in ['30', '31', '42', '58'] then begin
            AddText(Payment, 'creditPaymentAccNumber', DelChr(IBAN, '=', ' '));          // IBT-084
            AddText(Payment, 'payeeFinancialInstitutionId', SWIFTCode);                  // IBT-086
        end;
        Payments.Add(Payment);
        exit(Payments);
    end;

    local procedure GetPrecedingInvoiceDateTime(InvoiceNo: Code[20]): Text
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        if SalesInvoiceHeader.Get(InvoiceNo) then
            exit(DateTimeText(SalesInvoiceHeader."Posting Date"));    // IBT-026 (logic L07)
        exit('');
    end;

    // billFromLegalAgency / billToLegalAgency: [ { "agencyID": Registration Type (TL / EID / PAS / CD),
    // "agencyName": issuing authority } ] - as in the DPW sample.
    local procedure AddLegalAgency(var Doc: JsonObject; PropertyName: Text; AgencyID: Code[20]; AgencyName: Text)
    var
        Agencies: JsonArray;
        Agency: JsonObject;
    begin
        if AgencyID = '' then
            exit;
        Agency.Add('agencyID', AgencyID);
        AddText(Agency, 'agencyName', AgencyName);
        Agencies.Add(Agency);
        Doc.Add(PropertyName, Agencies);
    end;

    // Prefix = BillFrom / BillTo / ShipTo -> BillFromStreetName, BillFromCity, ...
    local procedure AddAddress(var Doc: JsonObject; Prefix: Text; Line1: Text; Line2: Text; City: Text; PostalCode: Text; Subdivision: Text; CountryISO: Code[10])
    var
        BreakPosition: Integer;
        CR: Char;
        LF: Char;
    begin
        CR := 13;
        LF := 10;
        BreakPosition := StrPos(Line1, Format(LF));
        if BreakPosition = 0 then
            BreakPosition := StrPos(Line1, Format(CR));
        if BreakPosition > 0 then begin
            Line2 := CopyStr(Line1, BreakPosition + 1) + ' ' + Line2;
            Line1 := CopyStr(Line1, 1, BreakPosition - 1);
        end;
        Line1 := NormalizeAddressLineBreaks(Line1);
        Line2 := NormalizeAddressLineBreaks(Line2);
        if Helper.TrimText(Line1) = '' then begin
            Line1 := Line2;
            Line2 := '';
        end;
        AddText(Doc, Prefix + 'StreetName', Line1);
        AddText(Doc, Prefix + 'AdditionalStreetName', Line2);
        AddText(Doc, Prefix + 'City', City);
        AddText(Doc, Prefix + 'PostCode', PostalCode);
        if CountryISO <> 'AE' then
            Subdivision := City;
        AddText(Doc, Prefix + 'CountrySubdivision', Subdivision);
        AddText(Doc, Prefix + 'Country', CountryISO);
    end;

    local procedure NormalizeAddressLineBreaks(Value: Text): Text
    var
        ResultText: Text;
        CurrentChar: Text;
        Index: Integer;
        CR: Char;
        LF: Char;
        PreviousWasBreak: Boolean;
    begin
        CR := 13;
        LF := 10;
        for Index := 1 to StrLen(Value) do begin
            CurrentChar := CopyStr(Value, Index, 1);
            if (CurrentChar = Format(CR)) or (CurrentChar = Format(LF)) then begin
                if not PreviousWasBreak then
                    ResultText += ' ';
                PreviousWasBreak := true;
            end else begin
                ResultText += CurrentChar;
                PreviousWasBreak := false;
            end;
        end;
        exit(Helper.TrimText(ResultText));
    end;

    // vatCategoryWiseTotal (IBG-23): one row per VAT category + rate with taxable amount and VAT.
    // Field names assumed from the item attributes - to be confirmed by DPW.
    local procedure BuildVatBreakdown(var VatBreakdown: JsonArray; var TempSalesLine: Record "Sales Line" temporary; NeedsAED: Boolean; AEDRate: Decimal)
    var
        Row: JsonObject;
        GroupKeys: List of [Text];
        Categories: Dictionary of [Text, Text];
        Rates: Dictionary of [Text, Decimal];
        Taxable: Dictionary of [Text, Decimal];
        Tax: Dictionary of [Text, Decimal];
        ExemptionCodes: Dictionary of [Text, Text];
        GroupKey: Text;
        TaxCategory: Code[10];
        Value: Decimal;
    begin
        TempSalesLine.Reset();
        if TempSalesLine.FindSet() then
            repeat
                if Helper.IsReportableLine(TempSalesLine) then begin
                    TaxCategory := Helper.GetTaxCategory(TempSalesLine);
                    GroupKey := TaxCategory + '|' + Format(TempSalesLine."VAT %", 0, 9);
                    if not GroupKeys.Contains(GroupKey) then begin
                        GroupKeys.Add(GroupKey);
                        Categories.Add(GroupKey, TaxCategory);
                        Rates.Add(GroupKey, TempSalesLine."VAT %");
                        Taxable.Add(GroupKey, 0);
                        Tax.Add(GroupKey, 0);
                        if TaxCategory in ['E', 'O'] then
                            ExemptionCodes.Add(GroupKey, Helper.GetVATExemptionCode(TempSalesLine))
                        else
                            ExemptionCodes.Add(GroupKey, '');
                    end;
                    Value := Taxable.Get(GroupKey) + TempSalesLine.Amount;
                    Taxable.Set(GroupKey, Value);
                    Value := Tax.Get(GroupKey) + (TempSalesLine."Amount Including VAT" - TempSalesLine.Amount);
                    Tax.Set(GroupKey, Value);
                end;
            until TempSalesLine.Next() = 0;

        foreach GroupKey in GroupKeys do begin
            Clear(Row);
            // Field names as in the DPW sample.
            Row.Add('vatCategoryTaxableAmount', Amount2(Taxable.Get(GroupKey)));           // IBT-116
            Row.Add('vatCategoryCode', Categories.Get(GroupKey));                          // IBT-118
            if Categories.Get(GroupKey) in ['E', 'O'] then
                Row.Add('vatCategoryTaxAmount', Amount2(0))
            else begin
                Row.Add('vatCategoryTaxAmount', Amount2(Tax.Get(GroupKey)));               // IBT-117
                Row.Add('vatCategoryRate', Rates.Get(GroupKey));                           // IBT-119
            end;
            AddText(Row, 'vatExemptionReason', ExemptionCodes.Get(GroupKey));              // VAT category exemption reason
            VatBreakdown.Add(Row);
        end;
    end;

    // E-Invoicing Code of the Transaction Type (Transaction Types page).
    local procedure GetTransactionTypeCode(TransactionTypeCode: Code[10]): Text
    var
        TransactionType: Record "Transaction Type";
    begin
        if TransactionTypeCode = '' then
            exit('');
        if not TransactionType.Get(TransactionTypeCode) then
            exit('');
        exit(Helper.TrimText(TransactionType."I2I E-Invoicing Code"));
    end;

    local procedure Flag(Condition: Boolean): Text
    begin
        if Condition then
            exit('1');
        exit('0');
    end;

    // Amounts with 2 decimals.
    local procedure Amount2(Value: Decimal): Decimal
    begin
        exit(Round(Value, 0.01));
    end;

    // Phone numbers: only digits, + and - (VAL0931).
    local procedure CleanPhone(Value: Text): Text
    begin
        exit(DelChr(Value, '=', DelChr(Value, '=', '0123456789+-')));
    end;

    local procedure AddText(var Target: JsonObject; PropertyName: Text; Value: Text)
    begin
        Value := Helper.TrimText(Value);
        if Value <> '' then
            Target.Add(PropertyName, Value);
    end;
}
