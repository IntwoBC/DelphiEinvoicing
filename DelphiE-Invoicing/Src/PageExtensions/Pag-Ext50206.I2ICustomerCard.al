pageextension 50206 "I2I Customer Card" extends "Customer Card"
{
    layout
    {
        modify(County)
        {
            Visible = false;
        }
        addafter("Country/Region Code")
        {
            field("I2I County"; Rec."I2I County")
            {
                ApplicationArea = All;
                CaptionClass = '3,' + CountyCaption;
                ToolTip = 'Specifies the county, state, or emirate of the customer.';
            }
        }
        // E-Invoicing FastTab right after Invoicing.
        addafter(Invoicing)
        {
            group("E-Invoicing")
            {
                field("I2I Peppol ID available"; Rec."I2I Peppol ID available")
                {
                    ApplicationArea = All;
                    ToolTip = 'Specifies whether the customer has its own Peppol ID. If not, e-invoices use the Domestic Peppol ID (customer in the UAE) or the Exports Peppol ID (customer outside the UAE) from Company Information.';
                }
                field("Peppol ID"; Rec."I2I Peppol ID")
                {
                    ApplicationArea = All;
                    Editable = Rec."I2I Peppol ID available";
                    ShowMandatory = Rec."I2I Peppol ID available";
                    ToolTip = 'Specifies the customer''s own Peppol ID as 0235:<10-digit TIN>. Used only when Peppol ID available is ticked.';
                }
                field("Registration Type"; Rec."I2I Registration Type")
                {
                    ApplicationArea = All;
                    ToolTip = 'Specifies the value of the Registration Type field.', Comment = '%';
                }
                field("Trade Lic. Iss. Authority"; Rec."I2I Trade Lic. Iss. Authority")
                {
                    ApplicationArea = All;
                    ToolTip = 'Specifies the value of the Trade Licence Issuing Authority field.', Comment = '%';
                }
                field("I2I Free Zone Entity"; Rec."I2I Free Zone Entity")
                {
                    ApplicationArea = All;
                    ToolTip = 'Specifies the value of the Free Zone Entity field.', Comment = '%';
                }
            }
        }
    }
    var
        CountyCaptionMgt: Codeunit "I2I County Caption Service";
        CountyCaption: Text;

    trigger OnAfterGetRecord()
    begin
        CountyCaption := CountyCaptionMgt.GetCountyCaption(Rec."Country/Region Code");
    end;
}
