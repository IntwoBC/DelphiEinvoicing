page 50216 "I2I E-Invoice Setup"
{
    ApplicationArea = All;
    Caption = 'E-Invoice Setup';
    PageType = Card;
    SourceTable = "I2I E-Invoice Setup";
    UsageCategory = Administration;
    InsertAllowed = false;
    DeleteAllowed = false;

    layout
    {
        area(Content)
        {
            group(Connection)
            {
                Caption = 'Connection (ASP Tax Global enriched API)';

                field("I2I Enabled"; Rec."I2I Enabled")
                {
                    ToolTip = 'Specifies whether e-invoicing is active. When off, posting checks are skipped and the SEND job does nothing.';
                }
                field("I2I ASP"; Rec."I2I ASP")
                {
                    ToolTip = 'Specifies the accredited service provider. Choose ASP Tax Global (DPW enriched API).';
                }
                field("I2I Environment"; Rec."I2I Environment")
                {
                    ToolTip = 'Specifies the environment. The auth-token and Base URL must belong to the same ASP environment.';

                    trigger OnValidate()
                    begin
                        SetTestPeriodVisible();
                        UpdateSecretFields();
                        CurrPage.Update();
                    end;
                }
                field("I2I Base URL"; Rec."I2I Base URL")
                {
                    ShowMandatory = true;
                    ToolTip = 'Specifies the ASP Tax Global E-Invoicing base URL for this environment (scheme and host only). The /enriched/v0.1/... paths are added automatically.';
                }
                field("I2I API Username"; Rec."I2I API Username")
                {
                    ShowMandatory = true;
                    ToolTip = 'Specifies the API username from DPW. With API Username, API Password, Client ID and Client Secret, Business Central gets the auth-token itself and renews it before it expires.';
                }
                field(APIPassword; I2IAPIPasswordText)
                {
                    ApplicationArea = All;
                    Caption = 'API Password';
                    ExtendedDatatype = Masked;
                    ShowMandatory = true;
                    ToolTip = 'Type the API password created in the DPW portal for the selected environment. It is kept in isolated storage. Clear the field to remove it.';

                    trigger OnValidate()
                    begin
                        if I2IAPIPasswordText <> '********' then
                            Rec.SetAPIPassword(I2IAPIPasswordText);
                        UpdateSecretFields();
                    end;
                }
                field("I2I Client ID"; Rec."I2I Client ID")
                {
                    ShowMandatory = true;
                    ToolTip = 'Specifies the client-id from DPW for the selected environment. Sent in the client-id header of the Authenticate API.';

                    trigger OnValidate()
                    begin
                        Rec.ClearCachedToken();
                    end;
                }
                field(APIClientSecret; I2IAPIClientSecretText)
                {
                    ApplicationArea = All;
                    Caption = 'Client Secret';
                    ExtendedDatatype = Masked;
                    ShowMandatory = true;
                    ToolTip = 'Type the client-secret from DPW for the selected environment. It is kept in isolated storage and sent in the client-secret header of the Authenticate API. Clear the field to remove it.';

                    trigger OnValidate()
                    begin
                        if I2IAPIClientSecretText <> '********' then
                            Rec.SetAPIClientSecret(I2IAPIClientSecretText);
                        UpdateSecretFields();
                    end;
                }
                field(TokenValidUntil; TokenValidUntil)
                {
                    ApplicationArea = All;
                    Caption = 'Token Valid Until';
                    Editable = false;
                    ToolTip = 'Specifies until when the auth-token from the Authenticate API is valid. Business Central gets a new one shortly before that.';
                }
                field(ClientSecret; I2IClientSecretText)
                {
                    ApplicationArea = All;
                    Caption = 'Auth Token (manual)';
                    ExtendedDatatype = Masked;
                    Importance = Additional;
                    ToolTip = 'Only needed without API Username / API Password: paste an auth-token from Postman (valid about 6 hours). With API Username / Password this holds the token that Business Central got itself.';

                    trigger OnValidate()
                    begin
                        if I2IClientSecretText <> '********' then
                            Rec.SetClientSecret(I2IClientSecretText);
                        if Rec.HasClientSecret() then
                            I2IClientSecretText := '********'
                        else
                            I2IClientSecretText := '';
                        UpdateSecretFields();
                    end;
                }
                field(APIKeyStored; APIKeyStored)
                {
                    ApplicationArea = All;
                    Caption = 'Auth Token stored';
                    Editable = false;
                    Importance = Additional;
                    ToolTip = 'Specifies whether an auth-token is stored for the selected environment.';
                }
                field("I2I Callback URL"; Rec."I2I Callback URL")
                {
                    ToolTip = 'Specifies the URL sent in the callback-URL header of Generate E-Invoice (must be whitelisted in ASP). Leave blank to rely on the REPORT job.';
                }
                field("I2I Token Path"; Rec."I2I Token Path")
                {
                    ToolTip = 'Specifies the path of the Authenticate API that returns the auth-token. Blank = /enriched/v0.1/authenticate/token.';
                }
                field("I2I Submit Path"; Rec."I2I Submit Path")
                {
                    ToolTip = 'Specifies the path of the save API that stores the document in ASP before generation. Blank = /enriched/v0.1/document/save.';
                }
                field("I2I Status Path"; Rec."I2I Status Path")
                {
                    ToolTip = 'Specifies the Generate E-Invoice Status path; %1 is replaced by the reference ID. Blank = /enriched/v0.1/reference/status?referenceId=%1.';
                }
                field("I2I Extra Headers"; Rec."I2I Extra Headers")
                {
                    ToolTip = 'Specifies extra HTTP headers as name: value pairs separated by semicolons. auth-token and content-type are always set by the extension.';
                }
                field("I2I Timeout (ms)"; Rec."I2I Timeout (ms)")
                {
                    ToolTip = 'Specifies the HTTP timeout in milliseconds. 0 = 60000.';
                }
            }
            group(RequestValues)
            {
                Caption = 'Request values';

                field("I2I Entity TIN"; Rec."I2I Entity TIN")
                {
                    ToolTip = 'Specifies the entity TIN (10 characters) registered in ASP. Blank = the first 10 digits of the TRN on Company Information.';
                }
                field("I2I Skip Save"; Rec."I2I Skip Save")
                {
                    ToolTip = 'Specifies that only Generate E-Invoice is called, because another process already saves the documents in ASP. When off, Save Documents saves and generates in one step.';
                }
                field("I2I Accept on Peppol Delivery"; Rec."I2I Accept on Peppol Delivery")
                {
                    ToolTip = 'Specifies that a document is Accepted as soon as Peppol reports Delivered. When off, the REPORT job waits for the tax authority (C5) response.';
                }
                field("I2I Auto Push Or Generate"; Rec."I2I Auto Push Or Generate")
                {
                    ToolTip = 'The save payload always sends PEDEL for this value. Stored legacy values are ignored.';
                }
                field("I2I Transaction Type"; Rec."I2I Transaction Type")
                {
                    ToolTip = 'Specifies the ASP transactionType of the save payload. Blank = NOR.';
                }
                field("I2I Document Purpose Code"; Rec."I2I Document Purpose Code")
                {
                    ToolTip = 'The save payload always sends PEDEL for this value. Stored legacy values are ignored.';
                }
            }
            group(Processing)
            {
                Caption = 'Processing';

                // Always shown; editable only outside PROD. (Visible bound to a variable is evaluated only when the
                // page opens, before the record is read, so the field stayed hidden.)
                field("I2I Test Start Date"; Rec."I2I Test Start Date")
                {
                    Editable = TestPeriodVisible;
                    Style = Attention;
                    ToolTip = 'Optional, STAGE / UAT only: the first posting date that is e-invoiced while testing. Blank = every posting date. The Go-Live Date does not apply outside PROD.';
                }
                field("I2I Go-Live Date"; Rec."I2I Go-Live Date")
                {
                    ToolTip = 'Specifies the first posting date that is e-invoiced in PROD. In STAGE / UAT it is ignored, so it never blocks sending.';
                }
                field("I2I Max Technical Retries"; Rec."I2I Max Technical Retries")
                {
                    ToolTip = 'Specifies how many times a technical failure is retried.';
                }
                field("I2I Default Unit Code"; Rec."I2I Default Unit Code")
                {
                    ToolTip = 'Specifies the UN/ECE unit code (IBT-130) used when a line has no unit of measure, or its unit has no International Standard Code. Use C62 (one / unit) for fees and services.';
                }

            }
        }
    }
    actions
    {
        area(Processing)
        {
            // STAGE / UAT only: shows the current auth-token (a new one is requested when needed) in a text box to copy,
            // e.g. for Postman. BC cannot write to the clipboard itself.
            action("I2I Copy Auth Token")
            {
                ApplicationArea = All;
                Caption = 'Copy Auth Token';
                ToolTip = 'Shows the current auth-token of the selected STAGE / UAT environment so you can copy it (Ctrl+A, Ctrl+C), for example into Postman. Not available in PROD.';
                Image = Copy;
                Enabled = TestPeriodVisible;
                Promoted = true;
                PromotedCategory = Process;
                PromotedOnly = true;

                trigger OnAction()
                var
                    APIClient: Codeunit "I2I E-Invoice API Client";
                    TokenViewer: Page "I2I E-Invoice Payload Viewer";
                    Token: Text;
                begin
                    if not Rec.IsTestEnvironment() then
                        Error(CopyTokenProdErr);
                    CurrPage.SaveRecord();
                    Commit();
                    Token := APIClient.GetAuthToken(Rec, false);
                    Commit();
                    UpdateSecretFields();
                    TokenViewer.SetPayload(Token);
                    if Rec.UsesAuthenticateAPI() then
                        TokenViewer.SetCaptions(StrSubstNo(TokenCaptionTxt, Rec."I2I Environment", Rec.GetTokenExpiresAt()), CopyHintTxt)
                    else
                        TokenViewer.SetCaptions(StrSubstNo(ManualTokenCaptionTxt, Rec."I2I Environment"), CopyHintTxt);
                    TokenViewer.RunModal();
                end;
            }
            action("I2I Test Connection")
            {
                ApplicationArea = All;
                Caption = 'Test Connection';
                ToolTip = 'Checks that Business Central can reach ASP with the Base URL and auth-token of the selected environment. Nothing is sent or created in ASP.';
                Image = TestReport;
                Promoted = true;
                PromotedCategory = Process;
                PromotedIsBig = true;
                PromotedOnly = true;

                trigger OnAction()
                var
                    APIClient: Codeunit "I2I E-Invoice API Client";
                    ResultText: Text;
                begin
                    CurrPage.SaveRecord();
                    Commit();
                    if APIClient.TestConnection(ResultText) then begin
                        UpdateSecretFields();
                        Message('%1', ResultText);
                    end
                    else
                        Error('%1', ResultText);
                end;
            }
            action("I2I Create Job Queue Entries")
            {
                ApplicationArea = All;
                Caption = 'Create Job Queue Entries';
                ToolTip = 'Creates the recurring jobs: SEND saves Open documents in ASP and requests E-Invoice generation, REPORT checks the generate status and the Peppol / C5 result.';
                Image = Setup;
                Promoted = true;
                PromotedCategory = Process;
                PromotedIsBig = true;
                PromotedOnly = true;

                trigger OnAction()
                var
                    JobQueueCreator: Codeunit "I2I E-Invoice Job Queue Create";
                begin
                    JobQueueCreator.CreateJobQueueEntries();
                    Message('E-Invoice Job Queue entries have been created or already exist.');
                end;
            }
        }
    }
    // A setup table has exactly one record. Create it the first time the page opens,
    // otherwise the card is empty and every field is read-only.
    trigger OnOpenPage()
    begin
        Rec.Reset();
        if not Rec.Get() then begin
            Rec.Init();
            Rec.Insert(true);
        end;
        SetTestPeriodVisible();
    end;

    trigger OnAfterGetRecord()
    begin
        SetTestPeriodVisible();
        UpdateSecretFields();
    end;

    // Secrets are per environment: show '********' when one is stored, never the value.
    local procedure UpdateSecretFields()
    begin
        APIKeyStored := Rec.HasClientSecret();
        I2IClientSecretText := MaskIfStored(Rec.HasClientSecret());
        I2IAPIPasswordText := MaskIfStored(Rec.HasAPIPassword());
        I2IAPIClientSecretText := MaskIfStored(Rec.HasAPIClientSecret());
        if Rec.UsesAuthenticateAPI() then
            TokenValidUntil := Rec.GetTokenExpiresAt()
        else
            TokenValidUntil := 0DT;
    end;

    local procedure MaskIfStored(IsStored: Boolean): Text
    begin
        if IsStored then
            exit('********');
        exit('');
    end;

    // A testing period is only possible outside PROD (STAGE / UAT), so the field is hidden in PROD.
    local procedure SetTestPeriodVisible()
    begin
        TestPeriodVisible := Rec."I2I Environment" <> Rec."I2I Environment"::PROD;
    end;

    var
        CopyTokenProdErr: Label 'Copy Auth Token is only available in STAGE / UAT.';
        TokenCaptionTxt: Label 'Auth Token (%1) - valid until %2', Comment = '%1 = environment, %2 = expiry date/time';
        ManualTokenCaptionTxt: Label 'Auth Token (%1) - manual token', Comment = '%1 = environment';
        CopyHintTxt: Label 'Select the token (Ctrl+A) and copy it (Ctrl+C)';
        I2IClientSecretText: Text;
        I2IAPIPasswordText: Text;
        I2IAPIClientSecretText: Text;
        TokenValidUntil: DateTime;
        APIKeyStored: Boolean;
        TestPeriodVisible: Boolean;
}
