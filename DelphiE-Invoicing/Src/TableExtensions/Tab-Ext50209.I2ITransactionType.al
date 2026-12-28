tableextension 50209 "I2I Transaction Type" extends "Transaction Type"
{
    fields
    {
        field(50200; "I2I E-Invoicing Code"; Code[30])
        {
            Caption = 'E-Invoicing Code';
            DataClassification = ToBeClassified;
        }
    }
}
