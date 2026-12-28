pageextension 50210 "I2I Transaction Types" extends "Transaction Types"
{
    layout
    {
        addafter(Description)
        {
            field("I2I E-Invoicing Code"; Rec."I2I E-Invoicing Code")
            {
                ApplicationArea = All;
                ToolTip = 'Specifies the e-invoicing code for the transaction type.';
            }
        }
    }
}
