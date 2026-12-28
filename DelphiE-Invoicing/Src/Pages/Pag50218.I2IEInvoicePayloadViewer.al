page 50218 "I2I E-Invoice Payload Viewer"
{
    ApplicationArea = All;
    Caption = 'I2I E-Invoice Payload Viewer';
    PageType = StandardDialog;

    layout
    {
        area(Content)
        {
            field(Payload; PayloadText)
            {
                ApplicationArea = All;
                Caption = 'Payload';
                CaptionClass = '3,' + FieldCaptionText;
                MultiLine = true;
                Editable = false;
                ToolTip = 'Displays the selected e-invoice payload.';
            }
        }
    }

    trigger OnOpenPage()
    begin
        if PageCaptionText <> '' then
            CurrPage.Caption := PageCaptionText;
        if FieldCaptionText = '' then
            FieldCaptionText := DefaultFieldCaptionTxt;
    end;

    var
        PayloadText: Text;
        PageCaptionText: Text;
        FieldCaptionText: Text;
        DefaultFieldCaptionTxt: Label 'Payload';

    procedure SetPayload(NewPayload: Text)
    begin
        PayloadText := NewPayload;
    end;

    // Optional: another page caption and field caption (e.g. when the viewer shows the auth-token to copy).
    procedure SetCaptions(NewPageCaption: Text; NewFieldCaption: Text)
    begin
        PageCaptionText := NewPageCaption;
        FieldCaptionText := NewFieldCaption;
    end;
}
