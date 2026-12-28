tableextension 50203 "I2I Sales Header" extends "Sales Header"
{
    fields
    {
        field(50200; "I2I Remittance Reference"; Text[100])
        {
            Caption = 'Remittance Reference';
            DataClassification = ToBeClassified;
        }
        field(50201; "I2I Invoice Period Start Date"; Date)
        {
            Caption = 'Invoicing Period Start Date';
            DataClassification = ToBeClassified;
        }
        field(50202; "I2I Invoice Period End Date"; Date)
        {
            Caption = 'Invoicing Period End Date';
            DataClassification = ToBeClassified;
        }
        field(50203; "I2I Customs Reference"; Text[50])
        {
            Caption = 'Customs Reference';
            DataClassification = ToBeClassified;
        }
        field(50204; "I2I Billing Frequency"; Code[10])
        {
            Caption = 'Billing Frequency';
            DataClassification = ToBeClassified;
            TableRelation = "I2I Billing Frequencies"."I2I Code";
        }
        field(50206; "I2I Sell-to County"; Code[20])
        {
            Caption = 'Sell-to County';
            TableRelation = "I2I Counties"."I2I County Code" where("I2I Country Region Code" = field("Sell-to Country/Region Code"));

            // Keep the standard field in step, so BC copies it to new documents and reports show it.
            trigger OnValidate()
            begin
                Rec."Sell-to County" := Rec."I2I Sell-to County";
            end;
        }
        field(50207; "I2I Bill-to County"; Code[20])
        {
            Caption = 'Bill-to County';
            TableRelation = "I2I Counties"."I2I County Code" where("I2I Country Region Code" = field("Bill-to Country/Region Code"));

            // Keep the standard field in step, so BC copies it to new documents and reports show it.
            trigger OnValidate()
            begin
                Rec."Bill-to County" := Rec."I2I Bill-to County";
            end;
        }
        field(50208; "I2I Ship-to County"; Code[20])
        {
            Caption = 'Ship-to County';
            TableRelation = "I2I Counties"."I2I County Code" where("I2I Country Region Code" = field("Ship-to Country/Region Code"));

            // Keep the standard field in step, so BC copies it to new documents and reports show it.
            trigger OnValidate()
            begin
                Rec."Ship-to County" := Rec."I2I Ship-to County";
            end;
        }
    }
}
