pageextension 50212 "I2I Sales Credit Memo" extends "Sales Credit Memo"
{
    layout
    {
        modify("Sell-to Customer Name")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Sell-to Address")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Sell-to City")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Sell-to Country/Region Code")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Reason Code")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Applies-to Doc. Type")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Applies-to Doc. No.")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Registration Number")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Bill-to Name")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Bill-to Address")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Bill-to City")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Bill-to Country/Region Code")
        {
            ShowMandatory = EInvoicingEnabled;
        }
        modify("Sell-to County")
        {
            Visible = false;
        }
        modify("Bill-to County")
        {
            Visible = false;
        }
        addafter("Sell-to Country/Region Code")
        {
            field("I2I Sell-to County"; Rec."I2I Sell-to County")
            {
                ApplicationArea = All;
                ShowMandatory = EInvoicingEnabled and SellToIsUAE;
                CaptionClass = '3,' + SellToCountyCaption;
                ToolTip = 'Specifies the county, state, or emirate of the sell-to address.';
            }
        }
        addafter("Bill-to Country/Region Code")
        {
            field("I2I Bill-to County"; Rec."I2I Bill-to County")
            {
                ApplicationArea = All;
                ShowMandatory = EInvoicingEnabled and BillToIsUAE;
                CaptionClass = '3,' + BillToCountyCaption;
                ToolTip = 'Specifies the county, state, or emirate of the bill-to address.';
            }
        }
        // E-Invoicing FastTab right after Credit Memo Details (same place as on the other sales documents).
        addafter("Credit Memo Details")
        {
            group("E-Invoicing")
            {
                field("I2I Remittance Reference"; Rec."I2I Remittance Reference")
                {
                    ApplicationArea = All;
                }
                field("I2I Invoice Period Start Date"; Rec."I2I Invoice Period Start Date")
                {
                    ApplicationArea = All;
                }
                field("I2I Invoice Period End Date"; Rec."I2I Invoice Period End Date")
                {
                    ApplicationArea = All;
                }
                field("I2I Customs Reference"; Rec."I2I Customs Reference")
                {
                    ApplicationArea = All;
                }
                field("I2I Billing Frequency"; Rec."I2I Billing Frequency")
                {
                    ApplicationArea = All;
                }
            }
        }
    }
    actions
    {
        addlast(Processing)
        {
            group("I2I E-Invoicing")
            {
                Caption = 'E-Invoicing';
                Image = Check;

                action("I2I Validate E-Invoice")
                {
                    ApplicationArea = All;
                    Caption = 'Validate E-Invoice';
                    ToolTip = 'Validate this sales credit memo for e-invoice (credit note) requirements before posting.';
                    Image = CreditMemo;

                    trigger OnAction()
                    var
                        ErrorDisplay: Codeunit "I2I E-Inv. Error Display";
                        HasWarnings: Boolean;
                    begin
                        // Errors (mandatory / conditional) and warnings (optional) open the Error Messages page.
                        if ErrorDisplay.CheckSalesDocument(Rec, HasWarnings) and not HasWarnings then
                            Message('The sales credit memo passed e-invoice validation and is ready for posting.');
                    end;
                }
            }
        }
        // Validate E-Invoice on the Home tab of the action bar.
        addlast(Category_Process)
        {
            actionref(I2I_ValidateEInvoice_Promoted; "I2I Validate E-Invoice") { }
        }
    }
    var
        CountyCaptionMgt: Codeunit "I2I County Caption Service";
        EInvoiceHelper: Codeunit "I2I E-Inv. Data Helper";
        EInvoicingEnabled: Boolean;
        SellToIsUAE: Boolean;
        BillToIsUAE: Boolean;
        SellToCountyCaption: Text;
        BillToCountyCaption: Text;

    trigger OnOpenPage()
    begin
        EInvoicingEnabled := EInvoiceHelper.IsEnabled();
    end;

    trigger OnAfterGetCurrRecord()
    begin
        SellToIsUAE := EInvoiceHelper.GetCountryISO(Rec."Sell-to Country/Region Code") = 'AE';
        BillToIsUAE := EInvoiceHelper.GetCountryISO(Rec."Bill-to Country/Region Code") = 'AE';
    end;

    trigger OnAfterGetRecord()
    begin
        SellToCountyCaption := CountyCaptionMgt.GetCountyCaption(Rec."Sell-to Country/Region Code");
        BillToCountyCaption := CountyCaptionMgt.GetCountyCaption(Rec."Bill-to Country/Region Code");
    end;
}
