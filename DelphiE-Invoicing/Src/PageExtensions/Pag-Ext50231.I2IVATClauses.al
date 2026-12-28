pageextension 50231 "I2I VAT Clauses" extends "VAT Clauses"
{
    layout
    {
        addafter("Description 2")
        {
            field("I2I Exemption Reason Code"; Rec."I2I Exemption Reason Code")
            {
                ApplicationArea = All;
                ToolTip = 'Not sent to ASP. For ASP the Code of the VAT clause itself is sent as the VATEX exemption reason code (IBT-186).';
            }
        }
    }
}
