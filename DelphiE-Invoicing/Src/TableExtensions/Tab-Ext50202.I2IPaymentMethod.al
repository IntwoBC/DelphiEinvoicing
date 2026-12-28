tableextension 50202 "I2I Payment Method" extends "Payment Method"
{
    fields
    {
        field(50200; "I2I Payment Means Caption"; Enum "I2I PINT Payment Means")
        {
            Caption = 'Payment Means Caption';
            DataClassification = ToBeClassified;
            trigger OnValidate()
            begin
                if DelChr(Format(Rec."I2I Payment Means Caption"), '<>', ' ') = '' then begin
                    Clear(Rec."I2I Payment Means Code");
                    exit;
                end;

                case Rec."I2I Payment Means Caption".AsInteger() of
                    0:
                        Clear(Rec."I2I Payment Means Code");
                    1:
                        Rec."I2I Payment Means Code" := '10';
                    2:
                        Rec."I2I Payment Means Code" := '20';
                    3:
                        Rec."I2I Payment Means Code" := '30';
                    4:
                        Rec."I2I Payment Means Code" := '49';
                    5:
                        Rec."I2I Payment Means Code" := '54';
                    6:
                        Rec."I2I Payment Means Code" := '55';
                    7:
                        Rec."I2I Payment Means Code" := '68';
                    8:
                        Rec."I2I Payment Means Code" := '1';
                    9:
                        Rec."I2I Payment Means Code" := '21';
                    10:
                        if Rec."I2I Payment Means Code" = '' then
                            Error(CustomPaymentMeansCodeRequiredErr)
                        else
                            Rec."I2I Payment Means Code" := Rec."I2I Payment Means Code";
                    else
                        Error(UnsupportedPaymentMeansErr);
                end;
            end;
        }
        field(50201; "I2I Payment Means Code"; Code[10])
        {
            Caption = 'Custom Payment Means Code';
            DataClassification = ToBeClassified;

            trigger OnValidate()
            begin
                if Rec."I2I Payment Means Caption".AsInteger() = 10 then
                    Rec."I2I Payment Means Code" := Rec."I2I Payment Means Code";
            end;
        }
    }

    var
        UnsupportedPaymentMeansErr: Label 'The selected payment means is not supported.';
        CustomPaymentMeansCodeRequiredErr: Label 'Enter a custom payment means code.';
}
