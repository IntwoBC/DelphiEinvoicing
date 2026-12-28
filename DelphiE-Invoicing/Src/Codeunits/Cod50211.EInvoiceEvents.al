codeunit 50211 "E-Invoice Events"
{
    // Copies the county onto posted documents after posting. Users only hold indirect Modify on posted
    // headers, so the codeunit grants it here.
    Permissions = tabledata "Sales Shipment Header" = RM, tabledata "Return Receipt Header" = RM,
                  tabledata "Sales Invoice Header" = RM, tabledata "Sales Cr.Memo Header" = RM,
                  tabledata "Purch. Rcpt. Header" = RM, tabledata "Return Shipment Header" = RM,
                  tabledata "Purch. Inv. Header" = RM, tabledata "Purch. Cr. Memo Hdr." = RM;

    [EventSubscriber(ObjectType::Table, Database::"Sales Header", OnAfterValidateEvent, "Sell-to Customer No.", false, false)]
    local procedure SalesHeaderOnAfterValidateSellToCustomerNo(var Rec: Record "Sales Header"; var xRec: Record "Sales Header"; CurrFieldNo: Integer)
    begin
        CopySalesCountyFromCustomer(Rec."Sell-to Customer No.", Rec."I2I Sell-to County");
        CopySalesCountyFromCustomer(Rec."Bill-to Customer No.", Rec."I2I Bill-to County");
        CopySalesCountyFromShipTo(Rec);
    end;

    [EventSubscriber(ObjectType::Table, Database::"Sales Header", OnAfterValidateEvent, "Bill-to Customer No.", false, false)]
    local procedure SalesHeaderOnAfterValidateBillToCustomerNo(var Rec: Record "Sales Header"; var xRec: Record "Sales Header"; CurrFieldNo: Integer)
    begin
        CopySalesCountyFromCustomer(Rec."Bill-to Customer No.", Rec."I2I Bill-to County");
    end;

    [EventSubscriber(ObjectType::Table, Database::"Sales Header", OnAfterValidateEvent, "Ship-to Code", false, false)]
    local procedure SalesHeaderOnAfterValidateShipToCode(var Rec: Record "Sales Header"; var xRec: Record "Sales Header"; CurrFieldNo: Integer)
    begin
        CopySalesCountyFromShipTo(Rec);
    end;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Sales-Post", OnAfterPostSalesDoc, '', false, false)]
    local procedure OnAfterPostSalesDoc(var SalesHeader: Record "Sales Header"; var GenJnlPostLine: Codeunit "Gen. Jnl.-Post Line"; SalesShptHdrNo: Code[20]; RetRcpHdrNo: Code[20]; SalesInvHdrNo: Code[20]; SalesCrMemoHdrNo: Code[20]; CommitIsSuppressed: Boolean; InvtPickPutaway: Boolean; var CustLedgerEntry: Record "Cust. Ledger Entry"; WhseShip: Boolean; WhseReceiv: Boolean; PreviewMode: Boolean)
    begin
        if PreviewMode then
            exit;

        if SalesShptHdrNo <> '' then begin
            SyncSalesShipmentCounty(SalesShptHdrNo, SalesHeader);
        end;
        if RetRcpHdrNo <> '' then begin
            SyncReturnReceiptCounty(RetRcpHdrNo, SalesHeader);
        end;
        if SalesInvHdrNo <> '' then begin
            SyncSalesInvoiceCounty(SalesInvHdrNo, SalesHeader);
        end;
        if SalesCrMemoHdrNo <> '' then begin
            SyncSalesCrMemoCounty(SalesCrMemoHdrNo, SalesHeader);
        end;
    end;

    [EventSubscriber(ObjectType::Table, Database::"Purchase Header", OnAfterValidateEvent, "Buy-from Vendor No.", false, false)]
    local procedure PurchaseHeaderOnAfterValidateBuyFromVendorNo(var Rec: Record "Purchase Header"; var xRec: Record "Purchase Header"; CurrFieldNo: Integer)
    begin
        CopyPurchaseCountyFromVendor(Rec."Buy-from Vendor No.", Rec."I2I Buy-from County");
        CopyPurchaseCountyFromVendor(Rec."Pay-to Vendor No.", Rec."I2I Pay-to County");
    end;

    [EventSubscriber(ObjectType::Table, Database::"Purchase Header", OnAfterValidateEvent, "Pay-to Vendor No.", false, false)]
    local procedure PurchaseHeaderOnAfterValidatePayToVendorNo(var Rec: Record "Purchase Header"; var xRec: Record "Purchase Header"; CurrFieldNo: Integer)
    begin
        CopyPurchaseCountyFromVendor(Rec."Pay-to Vendor No.", Rec."I2I Pay-to County");
    end;

    [EventSubscriber(ObjectType::Codeunit, Codeunit::"Purch.-Post", OnAfterPostPurchaseDoc, '', false, false)]
    local procedure OnAfterPostPurchaseDoc(var PurchaseHeader: Record "Purchase Header"; var GenJnlPostLine: Codeunit "Gen. Jnl.-Post Line"; PurchRcpHdrNo: Code[20]; RetShptHdrNo: Code[20]; PurchInvHdrNo: Code[20]; PurchCrMemoHdrNo: Code[20]; CommitIsSupressed: Boolean)
    begin
        if PurchRcpHdrNo <> '' then
            SyncPurchaseReceiptCounty(PurchRcpHdrNo, PurchaseHeader);
        if RetShptHdrNo <> '' then
            SyncReturnShipmentCounty(RetShptHdrNo, PurchaseHeader);
        if PurchInvHdrNo <> '' then
            SyncPurchaseInvoiceCounty(PurchInvHdrNo, PurchaseHeader);
        if PurchCrMemoHdrNo <> '' then
            SyncPurchaseCrMemoCounty(PurchCrMemoHdrNo, PurchaseHeader);
    end;

    local procedure CopySalesCountyFromCustomer(CustomerNo: Code[20]; var County: Code[20])
    var
        Customer: Record Customer;
    begin
        Clear(County);
        if CustomerNo = '' then
            exit;

        if Customer.Get(CustomerNo) then
            County := Customer."I2I County";
    end;

    local procedure CopySalesCountyFromShipTo(var SalesHeader: Record "Sales Header")
    var
        Customer: Record Customer;
        ShipToAddress: Record "Ship-to Address";
    begin
        Clear(SalesHeader."I2I Ship-to County");
        if SalesHeader."Ship-to Code" <> '' then begin
            if ShipToAddress.Get(SalesHeader."Sell-to Customer No.", SalesHeader."Ship-to Code") then
                SalesHeader."I2I Ship-to County" := ShipToAddress."I2I County";
            exit;
        end;

        if Customer.Get(SalesHeader."Sell-to Customer No.") then
            SalesHeader."I2I Ship-to County" := Customer."I2I County";
    end;

    local procedure CopyPurchaseCountyFromVendor(VendorNo: Code[20]; var County: Code[20])
    var
        Vendor: Record Vendor;
    begin
        Clear(County);
        if VendorNo = '' then
            exit;

        if Vendor.Get(VendorNo) then
            County := Vendor."I2I County";
    end;

    local procedure SyncSalesShipmentCounty(ShipmentNo: Code[20]; SalesHeader: Record "Sales Header")
    var
        SalesShipmentHeader: Record "Sales Shipment Header";
    begin
        SalesShipmentHeader.Get(ShipmentNo);
        SalesShipmentHeader."I2I Sell-to County" := SalesHeader."I2I Sell-to County";
        SalesShipmentHeader."I2I Bill-to County" := SalesHeader."I2I Bill-to County";
        SalesShipmentHeader."I2I Ship-to County" := SalesHeader."I2I Ship-to County";
        SalesShipmentHeader.Modify(false);
    end;

    local procedure SyncReturnReceiptCounty(ReceiptNo: Code[20]; SalesHeader: Record "Sales Header")
    var
        ReturnReceiptHeader: Record "Return Receipt Header";
    begin
        ReturnReceiptHeader.Get(ReceiptNo);
        ReturnReceiptHeader."I2I Sell-to County" := SalesHeader."I2I Sell-to County";
        ReturnReceiptHeader."I2I Bill-to County" := SalesHeader."I2I Bill-to County";
        ReturnReceiptHeader."I2I Ship-to County" := SalesHeader."I2I Ship-to County";
        ReturnReceiptHeader.Modify(false);
    end;

    local procedure SyncSalesInvoiceCounty(InvoiceNo: Code[20]; SalesHeader: Record "Sales Header")
    var
        SalesInvoiceHeader: Record "Sales Invoice Header";
    begin
        SalesInvoiceHeader.Get(InvoiceNo);
        SalesInvoiceHeader."I2I Sell-to County" := SalesHeader."I2I Sell-to County";
        SalesInvoiceHeader."I2I Bill-to County" := SalesHeader."I2I Bill-to County";
        SalesInvoiceHeader."I2I Ship-to County" := SalesHeader."I2I Ship-to County";
        SalesInvoiceHeader.Modify(false);
    end;

    local procedure SyncSalesCrMemoCounty(CreditMemoNo: Code[20]; SalesHeader: Record "Sales Header")
    var
        SalesCrMemoHeader: Record "Sales Cr.Memo Header";
    begin
        SalesCrMemoHeader.Get(CreditMemoNo);
        SalesCrMemoHeader."I2I Sell-to County" := SalesHeader."I2I Sell-to County";
        SalesCrMemoHeader."I2I Bill-to County" := SalesHeader."I2I Bill-to County";
        SalesCrMemoHeader."I2I Ship-to County" := SalesHeader."I2I Ship-to County";
        SalesCrMemoHeader.Modify(false);
    end;

    local procedure SyncPurchaseReceiptCounty(ReceiptNo: Code[20]; PurchaseHeader: Record "Purchase Header")
    var
        PurchaseReceiptHeader: Record "Purch. Rcpt. Header";
    begin
        PurchaseReceiptHeader.Get(ReceiptNo);
        PurchaseReceiptHeader."I2I Buy-from County" := PurchaseHeader."I2I Buy-from County";
        PurchaseReceiptHeader."I2I Pay-to County" := PurchaseHeader."I2I Pay-to County";
        PurchaseReceiptHeader.Modify(false);
    end;

    local procedure SyncReturnShipmentCounty(ShipmentNo: Code[20]; PurchaseHeader: Record "Purchase Header")
    var
        ReturnShipmentHeader: Record "Return Shipment Header";
    begin
        ReturnShipmentHeader.Get(ShipmentNo);
        ReturnShipmentHeader."I2I Buy-from County" := PurchaseHeader."I2I Buy-from County";
        ReturnShipmentHeader."I2I Pay-to County" := PurchaseHeader."I2I Pay-to County";
        ReturnShipmentHeader.Modify(false);
    end;

    local procedure SyncPurchaseInvoiceCounty(InvoiceNo: Code[20]; PurchaseHeader: Record "Purchase Header")
    var
        PurchaseInvoiceHeader: Record "Purch. Inv. Header";
    begin
        PurchaseInvoiceHeader.Get(InvoiceNo);
        PurchaseInvoiceHeader."I2I Buy-from County" := PurchaseHeader."I2I Buy-from County";
        PurchaseInvoiceHeader."I2I Pay-to County" := PurchaseHeader."I2I Pay-to County";
        PurchaseInvoiceHeader.Modify(false);
    end;

    local procedure SyncPurchaseCrMemoCounty(CreditMemoNo: Code[20]; PurchaseHeader: Record "Purchase Header")
    var
        PurchaseCrMemoHeader: Record "Purch. Cr. Memo Hdr.";
    begin
        PurchaseCrMemoHeader.Get(CreditMemoNo);
        PurchaseCrMemoHeader."I2I Buy-from County" := PurchaseHeader."I2I Buy-from County";
        PurchaseCrMemoHeader."I2I Pay-to County" := PurchaseHeader."I2I Pay-to County";
        PurchaseCrMemoHeader.Modify(false);
    end;
}