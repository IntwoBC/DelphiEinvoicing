codeunit 50212 "I2I E-Inv. Data Helper"
{
    // Shared lookups for the PINT-AE integration with the ASP Tax Global E-Invoicing enriched API.
    // Posted invoices, posted credit memos and unposted sales documents are copied into
    // temporary Sales Header / Sales Line records so that one validator and one JSON
    // builder serve every document type.

    procedure CopyPostedInvoice(SalesInvoiceHeader: Record "Sales Invoice Header"; var TempSalesHeader: Record "Sales Header" temporary; var TempSalesLine: Record "Sales Line" temporary)
    var
        SalesInvoiceLine: Record "Sales Invoice Line";
    begin
        ClearBuffers(TempSalesHeader, TempSalesLine);
        TempSalesHeader.Init();
        TempSalesHeader.TransferFields(SalesInvoiceHeader, false);
        TempSalesHeader."Document Type" := TempSalesHeader."Document Type"::Invoice;
        TempSalesHeader."No." := SalesInvoiceHeader."No.";
        ApplyCustomerFallbacks(TempSalesHeader);
        TempSalesHeader.Insert(false);

        SalesInvoiceLine.SetRange("Document No.", SalesInvoiceHeader."No.");
        if SalesInvoiceLine.FindSet() then
            repeat
                TempSalesLine.Init();
                TempSalesLine.TransferFields(SalesInvoiceLine, false);
                TempSalesLine."Document Type" := TempSalesHeader."Document Type";
                TempSalesLine."Document No." := SalesInvoiceLine."Document No.";
                TempSalesLine."Line No." := SalesInvoiceLine."Line No.";
                TempSalesLine.Insert(false);
            until SalesInvoiceLine.Next() = 0;
    end;

    procedure CopyPostedCreditMemo(SalesCrMemoHeader: Record "Sales Cr.Memo Header"; var TempSalesHeader: Record "Sales Header" temporary; var TempSalesLine: Record "Sales Line" temporary)
    var
        SalesCrMemoLine: Record "Sales Cr.Memo Line";
    begin
        ClearBuffers(TempSalesHeader, TempSalesLine);
        TempSalesHeader.Init();
        TempSalesHeader.TransferFields(SalesCrMemoHeader, false);
        TempSalesHeader."Document Type" := TempSalesHeader."Document Type"::"Credit Memo";
        TempSalesHeader."No." := SalesCrMemoHeader."No.";
        ApplyCustomerFallbacks(TempSalesHeader);
        ApplyInvoiceShipTo(TempSalesHeader);
        TempSalesHeader.Insert(false);

        SalesCrMemoLine.SetRange("Document No.", SalesCrMemoHeader."No.");
        if SalesCrMemoLine.FindSet() then
            repeat
                TempSalesLine.Init();
                TempSalesLine.TransferFields(SalesCrMemoLine, false);
                TempSalesLine."Document Type" := TempSalesHeader."Document Type";
                TempSalesLine."Document No." := SalesCrMemoLine."Document No.";
                TempSalesLine."Line No." := SalesCrMemoLine."Line No.";
                TempSalesLine.Insert(false);
            until SalesCrMemoLine.Next() = 0;
    end;

    procedure CopySalesDocument(SalesHeader: Record "Sales Header"; var TempSalesHeader: Record "Sales Header" temporary; var TempSalesLine: Record "Sales Line" temporary)
    var
        SalesLine: Record "Sales Line";
    begin
        ClearBuffers(TempSalesHeader, TempSalesLine);
        TempSalesHeader.Init();
        TempSalesHeader.TransferFields(SalesHeader);
        ApplyCustomerFallbacks(TempSalesHeader);
        ApplyInvoiceShipTo(TempSalesHeader);
        TempSalesHeader.Insert(false);

        SalesLine.SetRange("Document Type", SalesHeader."Document Type");
        SalesLine.SetRange("Document No.", SalesHeader."No.");
        // Orders / return orders can be invoiced in parts: only the lines invoiced now count.
        if SalesHeader."Document Type" in [SalesHeader."Document Type"::Order, SalesHeader."Document Type"::"Return Order"] then
            SalesLine.SetFilter("Qty. to Invoice", '<>0');
        if SalesLine.FindSet() then
            repeat
                TempSalesLine.Init();
                TempSalesLine.TransferFields(SalesLine);
                TempSalesLine.Insert(false);
            until SalesLine.Next() = 0;
    end;

    // The document wins; where it has no value, the bill-to customer's value is used (validation and payload).
    // Covers documents created before the customer card was completed, also already posted ones:
    //   VAT Registration No. (TRN)  - when the document's TRN is blank or not a valid 15-digit TRN
    //   Registration Number         - when blank on the document
    //   Payment Method Code         - when blank on the document
    //   Bill-to County (emirate)    - when blank on the document and the bill-to country matches the customer's
    procedure ApplyCustomerFallbacks(var TempSalesHeader: Record "Sales Header" temporary)
    var
        Customer: Record Customer;
    begin
        if TempSalesHeader."Bill-to Customer No." = '' then
            exit;
        if not Customer.Get(TempSalesHeader."Bill-to Customer No.") then
            exit;
        if (not IsValidTRN(TempSalesHeader."VAT Registration No.")) and (TrimText(Customer."VAT Registration No.") <> '') then
            TempSalesHeader."VAT Registration No." := Customer."VAT Registration No.";
        if TrimText(TempSalesHeader."Registration Number") = '' then
            TempSalesHeader."Registration Number" := Customer."Registration Number";
        if TempSalesHeader."Payment Method Code" = '' then
            TempSalesHeader."Payment Method Code" := Customer."Payment Method Code";
        if (TempSalesHeader."Bill-to County" = '') and (TempSalesHeader."Bill-to Country/Region Code" = Customer."Country/Region Code") then
            TempSalesHeader."Bill-to County" := Customer.County;
    end;

    // Credit documents: BC replaces the Ship-to address with the company's (or location's) own address, so the
    // deliver-to block (IBT-075 .. IBT-080, incl. ShipToCountrySubdivision) would differ from the invoice.
    // Validation and payload therefore use the ship-to of the original invoice (Applies-to Doc. No.).
    // Only the temporary copy changes. Without an original invoice the document's own ship-to is kept.
    local procedure ApplyInvoiceShipTo(var TempSalesHeader: Record "Sales Header" temporary)
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        if not (TempSalesHeader."Document Type" in [TempSalesHeader."Document Type"::"Credit Memo", TempSalesHeader."Document Type"::"Return Order"]) then
            exit;
        if (TempSalesHeader."Applies-to Doc. Type" <> TempSalesHeader."Applies-to Doc. Type"::Invoice) or (TempSalesHeader."Applies-to Doc. No." = '') then
            exit;
        if not SalesInvoiceHeader.Get(TempSalesHeader."Applies-to Doc. No.") then
            exit;
        TempSalesHeader."Ship-to Code" := SalesInvoiceHeader."Ship-to Code";
        TempSalesHeader."Ship-to Name" := SalesInvoiceHeader."Ship-to Name";
        TempSalesHeader."Ship-to Name 2" := SalesInvoiceHeader."Ship-to Name 2";
        TempSalesHeader."Ship-to Address" := SalesInvoiceHeader."Ship-to Address";
        TempSalesHeader."Ship-to Address 2" := SalesInvoiceHeader."Ship-to Address 2";
        TempSalesHeader."Ship-to City" := SalesInvoiceHeader."Ship-to City";
        TempSalesHeader."Ship-to Post Code" := SalesInvoiceHeader."Ship-to Post Code";
        TempSalesHeader."Ship-to County" := SalesInvoiceHeader."Ship-to County";
        TempSalesHeader."I2I Ship-to County" := SalesInvoiceHeader."I2I Ship-to County";
        TempSalesHeader."Ship-to Country/Region Code" := SalesInvoiceHeader."Ship-to Country/Region Code";
    end;

    local procedure ClearBuffers(var TempSalesHeader: Record "Sales Header" temporary; var TempSalesLine: Record "Sales Line" temporary)
    begin
        TempSalesHeader.Reset();
        TempSalesHeader.DeleteAll();
        TempSalesLine.Reset();
        TempSalesLine.DeleteAll();
    end;

    // ---------- Lines ----------

    procedure IsReportableLine(SalesLine: Record "Sales Line"): Boolean
    begin
        if SalesLine.Type = SalesLine.Type::" " then
            exit(false);
        exit((SalesLine.Quantity <> 0) or (SalesLine."Amount Including VAT" <> 0));
    end;

    procedure IsSupportedLineType(SalesLine: Record "Sales Line"): Boolean
    begin
        exit(SalesLine.Type in [SalesLine.Type::"G/L Account", SalesLine.Type::Item, SalesLine.Type::Resource, SalesLine.Type::"Charge (Item)"]);
    end;

    // BTAE-13 (logic L06): Goods = Item with Type Inventory. Everything else = Services.
    procedure IsGoodsLine(SalesLine: Record "Sales Line"): Boolean
    var
        Item: Record Item;
    begin
        if SalesLine.Type <> SalesLine.Type::Item then
            exit(false);
        if not Item.Get(SalesLine."No.") then
            exit(false);
        exit(Item.Type = Item.Type::Inventory);
    end;

    procedure GetItemTypeText(SalesLine: Record "Sales Line"): Text
    begin
        if IsGoodsLine(SalesLine) then
            exit('Goods');
        exit('Services');
    end;

    // BTAE-17: read from the G/L Account (C04.1) or the Item at sending time.
    procedure GetSACCode(SalesLine: Record "Sales Line"): Code[20]
    var
        GLAccount: Record "G/L Account";
        Item: Record Item;
    begin
        case SalesLine.Type of
            SalesLine.Type::"G/L Account":
                if GLAccount.Get(SalesLine."No.") then
                    exit(GLAccount."I2I SAC Code");
            SalesLine.Type::Item:
                if Item.Get(SalesLine."No.") then
                    exit(Item."I2I SAC Code");
        end;
        exit('');
    end;

    procedure GetSACScheme(): Code[10]
    var
        CompanyInformation: Record "Company Information";
    begin
        if CompanyInformation.Get() then
            if CompanyInformation."I2I SAC Scheme" <> '' then
                exit(CompanyInformation."I2I SAC Scheme");
        exit('SAC');
    end;

    procedure GetHSCode(SalesLine: Record "Sales Line"): Text
    var
        Item: Record Item;
    begin
        if SalesLine.Type <> SalesLine.Type::Item then
            exit('');
        if not Item.Get(SalesLine."No.") then
            exit('');
        exit(DelChr(Item."Tariff No.", '=', '. '));
    end;

    // IBT-130: the unit's International Standard Code; otherwise the Default Unit Code from E-Invoice Setup.
    procedure GetUnitCode(UnitOfMeasureCode: Code[10]): Text
    var
        UnitOfMeasure: Record "Unit of Measure";
    begin
        if UnitOfMeasureCode <> '' then
            if UnitOfMeasure.Get(UnitOfMeasureCode) then
                if UnitOfMeasure."International Standard Code" <> '' then
                    exit(UnitOfMeasure."International Standard Code");
        exit(GetDefaultUnitCode());
    end;

    // IBT-130 for a line: G/L Account lines always use the Default Unit Code on E-Invoice Setup;
    // other lines use their unit of measure (see GetUnitCode).
    procedure GetLineUnitCode(SalesLine: Record "Sales Line"): Text
    begin
        if SalesLine.Type = SalesLine.Type::"G/L Account" then
            exit(GetDefaultUnitCode());
        exit(GetUnitCode(SalesLine."Unit of Measure Code"));
    end;

    procedure GetDefaultUnitCode(): Text
    var
        Setup: Record "I2I E-Invoice Setup";
    begin
        if not Setup.Get() then
            exit('');
        exit(Setup."I2I Default Unit Code");
    end;

    procedure GetTaxCategory(SalesLine: Record "Sales Line"): Code[10]
    var
        VATPostingSetup: Record "VAT Posting Setup";
    begin
        if not VATPostingSetup.Get(SalesLine."VAT Bus. Posting Group", SalesLine."VAT Prod. Posting Group") then
            exit('');
        exit(UpperCase(VATPostingSetup."Tax Category"));
    end;

    // IBT-185 / IBT-186 (logic L09): VAT Clause on the VAT Posting Setup.
    // ClauseCode = Complyance exemption reason code from the clause (blank when not set).
    procedure GetVATClause(SalesLine: Record "Sales Line"; var ClauseCode: Text; var ClauseText: Text)
    var
        VATPostingSetup: Record "VAT Posting Setup";
        VATClause: Record "VAT Clause";
    begin
        ClauseCode := '';
        ClauseText := '';
        if not VATPostingSetup.Get(SalesLine."VAT Bus. Posting Group", SalesLine."VAT Prod. Posting Group") then
            exit;
        if VATPostingSetup."VAT Clause Code" = '' then
            exit;
        if not VATClause.Get(VATPostingSetup."VAT Clause Code") then
            exit;
        ClauseText := DelChr(VATClause.Description + ' ' + VATClause."Description 2", '<>', ' ');
        case VATClause."I2I Exemption Reason Code" of
            VATClause."I2I Exemption Reason Code"::CERTAIN_FINANCIAL_SERVICES:
                ClauseCode := 'CERTAIN_FINANCIAL_SERVICES';
            VATClause."I2I Exemption Reason Code"::RESIDENTIAL_UNITS:
                ClauseCode := 'RESIDENTIAL_UNITS';
            VATClause."I2I Exemption Reason Code"::BARE_LAND:
                ClauseCode := 'BARE_LAND';
            VATClause."I2I Exemption Reason Code"::LOCAL_PASSENGER_TRANSPORT:
                ClauseCode := 'LOCAL_PASSENGER_TRANSPORT';
        end;
    end;

    // IBT-186 for the ASP enriched API: the VAT Clause Code on the VAT Posting Setup is the VATEX code
    // (for example VATEX-AE-...), as set up for Z/E/O categories.
    procedure GetVATExemptionCode(SalesLine: Record "Sales Line"): Text
    var
        VATPostingSetup: Record "VAT Posting Setup";
    begin
        if not VATPostingSetup.Get(SalesLine."VAT Bus. Posting Group", SalesLine."VAT Prod. Posting Group") then
            exit('');
        exit(VATPostingSetup."VAT Clause Code");
    end;

    // ---------- Parties ----------

    procedure CleanTRN(RawTRN: Text): Text
    begin
        exit(DelChr(RawTRN, '=', ' -'));
    end;

    procedure IsValidTRN(RawTRN: Text): Boolean
    var
        TRN: Text;
    begin
        TRN := CleanTRN(RawTRN);
        exit((StrLen(TRN) = 15) and (DelChr(TRN, '=', '0123456789') = ''));
    end;

    // Peppol ID is stored as "0235:1234567890" (C01.1 / C02.1). Without a stored ID, a UAE
    // TRN gives the participant ID: scheme 0235 + first 10 digits (the TIN).
    procedure GetPeppolID(StoredPeppolID: Text; RawTRN: Text; var Scheme: Text; var ParticipantID: Text): Boolean
    var
        Value: Text;
        Position: Integer;
    begin
        Scheme := '';
        ParticipantID := '';
        Value := DelChr(StoredPeppolID, '<>', ' ');
        if Value <> '' then begin
            Position := StrPos(Value, ':');
            if Position > 1 then begin
                Scheme := CopyStr(Value, 1, Position - 1);
                ParticipantID := CopyStr(Value, Position + 1);
            end else begin
                Scheme := UAEPeppolSchemeTxt;
                ParticipantID := Value;
            end;
        end else
            if IsValidTRN(RawTRN) then begin
                Scheme := UAEPeppolSchemeTxt;
                ParticipantID := CopyStr(CleanTRN(RawTRN), 1, 10);
            end;
        exit(ParticipantID <> '');
    end;

    // Buyer Peppol ID (IBT-049):
    //   1. Customer "Peppol ID available" ticked -> the customer's own Peppol ID.
    //   2. Otherwise, buyer in the UAE (AE)      -> Company Information "Domestic Peppol ID".
    //   3. Otherwise                             -> Company Information "Exports Peppol ID".
    // The value can be "scheme:id" or just the id (scheme 0235 is then assumed).
    procedure GetBuyerPeppolID(Customer: Record Customer; BuyerCountryISO: Code[10]; var Scheme: Text; var ParticipantID: Text): Boolean
    begin
        exit(GetPeppolID(GetBuyerPeppolIDSource(Customer, BuyerCountryISO), '', Scheme, ParticipantID));
    end;

    procedure GetBuyerPeppolIDSource(Customer: Record Customer; BuyerCountryISO: Code[10]): Text
    var
        CompanyInformation: Record "Company Information";
    begin
        if Customer."I2I Peppol ID available" then
            exit(Customer."I2I Peppol ID");
        if not CompanyInformation.Get() then
            exit('');
        if BuyerCountryISO = 'AE' then
            exit(CompanyInformation."I2I Domestic Peppol ID");
        exit(CompanyInformation."I2I Exports Peppol ID");
    end;

    procedure GetCountryISO(CountryRegionCode: Code[10]): Code[10]
    var
        CountryRegion: Record "Country/Region";
    begin
        if CountryRegionCode = '' then
            exit('');
        if not CountryRegion.Get(CountryRegionCode) then
            exit('');
        exit(CountryRegion."ISO Code");
    end;

    // The extension's County fields (I2I Counties table) hold the emirate code; the standard
    // County field is the fallback.
    procedure GetEmirate(I2ICounty: Code[20]; StandardCounty: Text): Text
    begin
        if I2ICounty <> '' then
            exit(UpperCase(DelChr(I2ICounty, '<>', ' ')));
        exit(UpperCase(DelChr(StandardCounty, '<>', ' ')));
    end;

    // IBT-039 / IBT-054 / IBT-079 country subdivision. UAE: the emirate code. Elsewhere: the County Name of the
    // I2I County (I2I Counties list), else the I2I County code, else the standard County text.
    procedure GetSubdivision(I2ICounty: Code[20]; StandardCounty: Text; CountryRegionCode: Code[10]): Text
    var
        Counties: Record "I2I Counties";
    begin
        if GetCountryISO(CountryRegionCode) = 'AE' then
            exit(GetEmirate(I2ICounty, StandardCounty));
        if I2ICounty <> '' then begin
            if Counties.Get(CountryRegionCode, I2ICounty) then
                if TrimText(Counties."I2I County Name") <> '' then
                    exit(TrimText(Counties."I2I County Name"));
            exit(I2ICounty);
        end;
        exit(TrimText(StandardCounty));
    end;

    // Buyer subdivision: the document's Bill-to county, else the Bill-to Customer's (same country only).
    procedure GetBuyerSubdivision(SalesHeader: Record "Sales Header"): Text
    var
        Customer: Record Customer;
        Subdivision: Text;
    begin
        Subdivision := GetSubdivision(SalesHeader."I2I Bill-to County", SalesHeader."Bill-to County", SalesHeader."Bill-to Country/Region Code");
        if Subdivision <> '' then
            exit(Subdivision);
        if Customer.Get(SalesHeader."Bill-to Customer No.") then
            if Customer."Country/Region Code" = SalesHeader."Bill-to Country/Region Code" then
                exit(GetSubdivision(Customer."I2I County", Customer.County, Customer."Country/Region Code"));
        exit('');
    end;

    // ISO country of an address. A blank Country/Region Code means the company's own country in BC
    // (a domestic address), so it resolves to the company's country, and to AE when that is blank too.
    procedure GetAddressCountryISO(CountryRegionCode: Code[10]): Code[10]
    var
        CompanyInformation: Record "Company Information";
        CountryISO: Code[10];
    begin
        if CountryRegionCode <> '' then
            exit(GetCountryISO(CountryRegionCode));
        if CompanyInformation.Get() then
            CountryISO := GetCountryISO(CompanyInformation."Country/Region Code");
        if CountryISO = '' then
            CountryISO := 'AE';
        exit(CountryISO);
    end;

    // IBT-080 delivery country (ISO). Blank Ship-to Country/Region Code = domestic (company country).
    procedure GetShipToCountryISO(SalesHeader: Record "Sales Header"): Code[10]
    begin
        exit(GetAddressCountryISO(SalesHeader."Ship-to Country/Region Code"));
    end;

    // IBT-079 delivery subdivision (domestic and export):
    //   Ship-to country UAE  -> the emirate (County): the document's Ship-to County, else the Ship-to Address card
    //                           (when a Ship-to Code is used), else the Sell-to Customer card - a card is used only
    //                           when it is also in the UAE.
    //   Any other country    -> the Ship-to City.
    procedure GetShipToSubdivision(SalesHeader: Record "Sales Header"): Text
    var
        Customer: Record Customer;
        ShipToAddress: Record "Ship-to Address";
        Emirate: Text;
    begin
        if GetShipToCountryISO(SalesHeader) <> 'AE' then
            exit(TrimText(SalesHeader."Ship-to City"));

        Emirate := GetEmirate(SalesHeader."I2I Ship-to County", SalesHeader."Ship-to County");
        if Emirate <> '' then
            exit(Emirate);
        if SalesHeader."Ship-to Code" <> '' then
            if ShipToAddress.Get(SalesHeader."Sell-to Customer No.", SalesHeader."Ship-to Code") then
                if GetAddressCountryISO(ShipToAddress."Country/Region Code") = 'AE' then begin
                    Emirate := GetEmirate(ShipToAddress."I2I County", ShipToAddress.County);
                    if Emirate <> '' then
                        exit(Emirate);
                end;
        if Customer.Get(SalesHeader."Sell-to Customer No.") then
            if GetAddressCountryISO(Customer."Country/Region Code") = 'AE' then
                exit(GetEmirate(Customer."I2I County", Customer.County));
        exit('');
    end;

    procedure IsValidEmirate(EmirateCode: Text): Boolean
    begin
        exit(EmirateCode in ['AUH', 'DXB', 'SHJ', 'AJM', 'UAQ', 'RAK', 'FUJ']);
    end;

    procedure GetTaxScheme(): Code[10]
    var
        CompanyInformation: Record "Company Information";
    begin
        if CompanyInformation.Get() then
            if CompanyInformation."I2I Tax Scheme" <> '' then
                exit(CompanyInformation."I2I Tax Scheme");
        exit('VAT');
    end;

    // ---------- Currency (logic L02 - L04) ----------

    procedure GetCurrencyISO(CurrencyCode: Code[10]): Code[10]
    var
        Currency: Record Currency;
    begin
        if CurrencyCode = '' then
            exit('');
        if Currency.Get(CurrencyCode) then
            if Currency."ISO Code" <> '' then
                exit(Currency."ISO Code");
        exit(CurrencyCode);
    end;

    // IBT-005: document currency; blank = LCY (USD for Aditum).
    procedure GetDocumentCurrencyISO(CurrencyCode: Code[10]): Code[10]
    var
        GeneralLedgerSetup: Record "General Ledger Setup";
    begin
        if CurrencyCode = '' then begin
            GeneralLedgerSetup.Get();
            exit(GetCurrencyISO(GeneralLedgerSetup."LCY Code"));
        end;
        exit(GetCurrencyISO(CurrencyCode));
    end;

    // BC currency code of the tax accounting currency (AED), from Company Information.
    procedure GetTaxCurrencyCode(): Code[10]
    var
        CompanyInformation: Record "Company Information";
    begin
        if CompanyInformation.Get() then
            if CompanyInformation."I2I Tax Currency" <> '' then
                exit(CompanyInformation."I2I Tax Currency");
        exit('AED');
    end;

    procedure GetTaxCurrencyISO(): Code[10]
    begin
        exit(GetCurrencyISO(GetTaxCurrencyCode()));
    end;

    // AED per 1 unit of document currency.
    // AEDPerLCY comes from Currency Exchange Rate (latest Starting Date <= Posting Date).
    // Blank currency (USD) = AEDPerLCY; other currencies = AEDPerLCY / Currency Factor.
    procedure TryGetAEDRate(CurrencyCode: Code[10]; CurrencyFactor: Decimal; PostingDate: Date; var Rate: Decimal): Boolean
    var
        CurrencyExchangeRate: Record "Currency Exchange Rate";
        GeneralLedgerSetup: Record "General Ledger Setup";
        AEDPerLCY: Decimal;
    begin
        Rate := 0;
        GeneralLedgerSetup.Get();
        if GetCurrencyISO(GeneralLedgerSetup."LCY Code") = GetTaxCurrencyISO() then
            AEDPerLCY := 1
        else begin
            CurrencyExchangeRate.SetRange("Currency Code", GetTaxCurrencyCode());
            CurrencyExchangeRate.SetRange("Starting Date", 0D, PostingDate);
            CurrencyExchangeRate.SetRange("Relational Currency Code", '');
            if not CurrencyExchangeRate.FindLast() then
                exit(false);
            if (CurrencyExchangeRate."Exchange Rate Amount" = 0) or (CurrencyExchangeRate."Relational Exch. Rate Amount" = 0) then
                exit(false);
            AEDPerLCY := CurrencyExchangeRate."Exchange Rate Amount" / CurrencyExchangeRate."Relational Exch. Rate Amount";
        end;

        if CurrencyCode = '' then
            Rate := AEDPerLCY
        else begin
            if CurrencyFactor = 0 then
                exit(false);
            Rate := AEDPerLCY / CurrencyFactor;
        end;
        Rate := Round(Rate, 0.000001);
        exit(Rate > 0);
    end;

    procedure ToAED(Amount: Decimal; Rate: Decimal): Decimal
    begin
        exit(Round(Amount * Rate, 0.01));
    end;

    // ---------- Header values ----------

    // IBT-081 from the Payment Method (C06.1) as a name (30 = CREDIT_TRANSFER); used by the validator.
    procedure GetPaymentMeansCode(PaymentMethodCode: Code[10]): Text
    var
        PaymentMethod: Record "Payment Method";
    begin
        if PaymentMethodCode = '' then
            exit('');
        if not PaymentMethod.Get(PaymentMethodCode) then
            exit('');
        case PaymentMethod."I2I Payment Means Caption" of
            PaymentMethod."I2I Payment Means Caption"::"10":
                exit('IN_CASH');
            PaymentMethod."I2I Payment Means Caption"::"20":
                exit('CHEQUE');
            PaymentMethod."I2I Payment Means Caption"::"30":
                exit('CREDIT_TRANSFER');
            PaymentMethod."I2I Payment Means Caption"::"49":
                exit('DIRECT_DEBIT');
            PaymentMethod."I2I Payment Means Caption"::"54":
                exit('CREDIT_CARD');
            PaymentMethod."I2I Payment Means Caption"::"55":
                exit('DEBIT_CARD');
            PaymentMethod."I2I Payment Means Caption"::"68":
                exit('ONLINE_PAYMENT_SERVICE');
            PaymentMethod."I2I Payment Means Caption"::"1":
                exit('INSTRUMENT_NOT_DEFINED');
            PaymentMethod."I2I Payment Means Caption"::"21":
                exit('BANKERS_DRAFT');
        end;
        exit('');
    end;

    // IBT-081 as the UNTDID 4461 code that the ASP enriched API expects in documentPayments[].paymentMode.
    procedure GetPaymentMeansNumber(PaymentMethodCode: Code[10]): Text
    var
        PaymentMethod: Record "Payment Method";
    begin
        if PaymentMethodCode = '' then
            exit('');
        if not PaymentMethod.Get(PaymentMethodCode) then
            exit('');
        case PaymentMethod."I2I Payment Means Caption" of
            PaymentMethod."I2I Payment Means Caption"::"10":
                exit('10');
            PaymentMethod."I2I Payment Means Caption"::"20":
                exit('20');
            PaymentMethod."I2I Payment Means Caption"::"30":
                exit('30');
            PaymentMethod."I2I Payment Means Caption"::"49":
                exit('49');
            PaymentMethod."I2I Payment Means Caption"::"54":
                exit('54');
            PaymentMethod."I2I Payment Means Caption"::"55":
                exit('55');
            PaymentMethod."I2I Payment Means Caption"::"68":
                exit('68');
            PaymentMethod."I2I Payment Means Caption"::"1":
                exit('1');
            PaymentMethod."I2I Payment Means Caption"::"21":
                exit('21');
        end;
        exit('');
    end;

    // BTAE-03 value from the Reason Code on the credit memo (C07.1).
    procedure GetCreditNoteReason(ReasonCodeCode: Code[10]): Text
    var
        ReasonCode: Record "Reason Code";
    begin
        if ReasonCodeCode = '' then
            exit('');
        if not ReasonCode.Get(ReasonCodeCode) then
            exit('');
        case ReasonCode."I2I Credit Note Reason" of
            ReasonCode."I2I Credit Note Reason"::SUPPLY_CANCELLED:
                exit('SUPPLY_CANCELLED');
            ReasonCode."I2I Credit Note Reason"::TAX_TREATMENT_CHANGED:
                exit('TAX_TREATMENT_CHANGED');
            ReasonCode."I2I Credit Note Reason"::CONSIDERATION_ALTERED:
                exit('CONSIDERATION_ALTERED');
            ReasonCode."I2I Credit Note Reason"::GOODS_OR_SERVICES_RETURNED:
                exit('GOODS_OR_SERVICES_RETURNED');
            ReasonCode."I2I Credit Note Reason"::TAX_APPLIED_IN_ERROR:
                exit('TAX_APPLIED_IN_ERROR');
            ReasonCode."I2I Credit Note Reason"::VOLUME_DISCOUNT:
                exit('VOLUME_DISCOUNT');
        end;
        exit('');
    end;

    // IBT-008 / BTAE-06. The Billing Frequencies code is Code[10], so the longer values
    // (ONCE_IN_15_DAYS, HALF_YEARLY, ...) can be kept in the Name field instead.
    procedure GetBillingFrequency(BillingFrequencyCode: Code[10]): Text
    var
        BillingFrequencies: Record "I2I Billing Frequencies";
        Value: Text;
    begin
        if BillingFrequencyCode = '' then
            exit('');
        if IsValidBillingFrequency(BillingFrequencyCode) then
            exit(BillingFrequencyCode);
        if BillingFrequencies.Get(BillingFrequencyCode) then begin
            Value := UpperCase(DelChr(BillingFrequencies."I2I Description", '<>', ' '));
            if IsValidBillingFrequency(Value) then
                exit(Value);
        end;
        exit('');
    end;

    local procedure IsValidBillingFrequency(Value: Text): Boolean
    begin
        exit(Value in ['DAILY', 'WEEKLY', 'ONCE_IN_15_DAYS', 'MONTHLY', 'ONCE_IN_45_DAYS', 'ONCE_IN_60_DAYS', 'QUARTERLY', 'HALF_YEARLY', 'YEARLY', 'OTHERS']);
    end;

    // ---------- Formatting ----------

    procedure DateText(Value: Date): Text
    begin
        exit(Format(Value, 0, '<Year4>-<Month,2>-<Day,2>'));
    end;

    procedure GuidText(Value: Guid): Text
    begin
        exit(LowerCase(DelChr(Format(Value), '=', '{}')));
    end;

    procedure TrimText(Value: Text): Text
    begin
        exit(DelChr(Value, '<>', ' '));
    end;

    // ---------- Setup ----------

    procedure GetEnvironmentText(Setup: Record "I2I E-Invoice Setup"): Text
    begin
        if Setup."I2I Environment" = Setup."I2I Environment"::PROD then
            exit('production');
        exit('sandbox');
    end;

    procedure GetPurposeText(Setup: Record "I2I E-Invoice Setup"): Text
    begin
        if Setup."I2I Purpose" = Setup."I2I Purpose"::validate then
            exit('validate');
        exit('invoicing');
    end;

    // Complyance only - no longer used by the ASP integration.
    procedure GetSourceText(Setup: Record "I2I E-Invoice Setup"): Text
    begin
        if TrimText(Setup."I2I Source Name") <> '' then begin
            if TrimText(Setup."I2I Source Version") <> '' then
                exit(TrimText(Setup."I2I Source Name") + ':' + TrimText(Setup."I2I Source Version"));
            exit(TrimText(Setup."I2I Source Name"));
        end;
        if Setup."I2I Source" <> '' then
            exit(Setup."I2I Source");
        exit('aditum-bc:1.0.0');
    end;

    procedure IsEnabled(): Boolean
    var
        Setup: Record "I2I E-Invoice Setup";
    begin
        if not Setup.Get() then
            exit(false);
        exit(Setup."I2I Enabled");
    end;

    // ---------- Go-Live: the one rule for what is in scope ----------
    // A document is e-invoiced only when E-Invoice Setup is Enabled and its posting date is in scope:
    //   PROD        - on or after the Go-Live Date (no date = not active, so history is never sent by accident);
    //   STAGE / UAT - the Go-Live Date never blocks: on or after the Test Start Date, or any date when it is blank.
    procedure IsEInvoicingActive(PostingDate: Date): Boolean
    var
        Setup: Record "I2I E-Invoice Setup";
    begin
        if not Setup.Get() then
            exit(false);
        if not Setup."I2I Enabled" then
            exit(false);
        exit(Setup.IsPostingDateInScope(PostingDate));
    end;

    // Stops with a clear reason when a posted document is outside the e-invoicing scope.
    procedure TestDocumentInScope(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20])
    var
        Setup: Record "I2I E-Invoice Setup";
        PostingDate: Date;
    begin
        PostingDate := GetPostedDocumentDate(DocumentType, DocumentNo);
        if IsEInvoicingActive(PostingDate) then
            exit;
        if not Setup.Get() then
            Error(NotActiveErr);
        if (not Setup."I2I Enabled") or (not Setup.IsScopeConfigured()) then
            Error(NotActiveErr);
        if Setup.IsTestingPeriodActive() then
            Error(BeforeTestStartErr, DocumentType, DocumentNo, PostingDate, Setup."I2I Test Start Date");
        Error(BeforeGoLiveErr, DocumentType, DocumentNo, PostingDate, Setup."I2I Go-Live Date");
    end;

    procedure GetPostedDocumentDate(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]): Date
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
        SalesCrMemoHeader: Record "Sales Cr.Memo Header";
    begin
        case DocumentType of
            DocumentType::Invoice:
                if SalesInvoiceHeader.Get(DocumentNo) then
                    exit(SalesInvoiceHeader."Posting Date");
            DocumentType::"Credit Memo":
                if SalesCrMemoHeader.Get(DocumentNo) then
                    exit(SalesCrMemoHeader."Posting Date");
        end;
        exit(0D);
    end;

    // ---------- Seller values (Company Information) ----------

    procedure GetSellerPeppolIDValue(): Text
    var
        CompanyInformation: Record "Company Information";
    begin
        if CompanyInformation.Get() then
            exit(CompanyInformation."I2I Peppol ID");
        exit('');
    end;

    procedure GetSellerRegistrationType(): Code[20]
    var
        CompanyInformation: Record "Company Information";
    begin
        if CompanyInformation.Get() then
            exit(CompanyInformation."I2I Registration Type");
        exit('');
    end;

    procedure GetSellerAuthorityName(): Text
    var
        CompanyInformation: Record "Company Information";
    begin
        if CompanyInformation.Get() then
            exit(CompanyInformation."I2I Trade Lic. Iss. Authority");
        exit('');
    end;

    procedure GetSellerEmirate(): Text
    var
        CompanyInformation: Record "Company Information";
    begin
        if CompanyInformation.Get() then
            exit(GetEmirate(CompanyInformation."I2I County", CompanyInformation.County));
        exit('');
    end;

    var
        UAEPeppolSchemeTxt: Label '0235', Locked = true;
        NotActiveErr: Label 'E-invoicing is not active. On E-Invoice Setup, turn on Enabled (in PROD also set the Go-Live Date).';
        BeforeTestStartErr: Label '%1 %2 was posted on %3, before the Test Start Date (%4). Clear or change the Test Start Date on E-Invoice Setup to include it.', Comment = '%1 = document type, %2 = no., %3 = posting date, %4 = test start date';
        BeforeGoLiveErr: Label '%1 %2 was posted on %3, before the e-invoicing Go-Live Date (%4). Documents posted before go-live are not e-invoiced.', Comment = '%1 = document type, %2 = no., %3 = posting date, %4 = go-live date';
}
