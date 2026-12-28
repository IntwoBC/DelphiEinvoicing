codeunit 50204 "I2I E-Invoice Log Mgt."
{
    Permissions = tabledata "I2I E-Invoice Log Entry" = RIM;

    procedure StartEntry(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20]): Integer
    var
        LogEntry: Record "I2I E-Invoice Log Entry";
    begin
        LogEntry.SetRange("I2I Document Type", DocumentType);
        LogEntry.SetRange("I2I Document No.", DocumentNo);
        if LogEntry.FindLast() then
            if LogEntry."I2I Status" = LogEntry."I2I Status"::"In Progress" then begin
                LogEntry."I2I Attempt Count" += 1;
                LogEntry.Modify();
                exit(LogEntry."I2I Entry No.");
            end;

        // Init() keeps the primary key; clear it so AutoIncrement assigns a new Entry No.
        LogEntry.Reset();
        LogEntry.Init();
        LogEntry."I2I Entry No." := 0;
        LogEntry."I2I Document Type" := DocumentType;
        LogEntry."I2I Document No." := DocumentNo;
        LogEntry."I2I Event Type" := LogEntry."I2I Event Type"::Created;
        LogEntry."I2I Status" := LogEntry."I2I Status"::"In Progress";
        LogEntry."I2I Attempt Count" := 1;
        LogEntry.Insert(true);
        LogEntry."I2I Client Transmission ID" := CopyStr(DocumentNo + '-' + Format(LogEntry."I2I Entry No."), 1, MaxStrLen(LogEntry."I2I Client Transmission ID"));
        LogEntry.Modify();
        exit(LogEntry."I2I Entry No.");
    end;

    procedure UpdateEntry(EntryNo: Integer; EventType: Enum "I2I E-Invoice Event Type"; Status: Enum "I2I E-Invoice Status"; HTTPStatusCode: Integer; TransmissionID: Text; MessageText: Text; RequestPayload: Text; ResponsePayload: Text)
    var
        LogEntry: Record "I2I E-Invoice Log Entry";
        OutStr: OutStream;
    begin
        LogEntry.Get(EntryNo);
        LogEntry."I2I Event Type" := EventType;
        LogEntry."I2I Status" := Status;
        if HTTPStatusCode <> 0 then
            LogEntry."I2I HTTP Status Code" := HTTPStatusCode;
        if TransmissionID <> '' then
            LogEntry."I2I Transmission ID" := CopyStr(TransmissionID, 1, MaxStrLen(LogEntry."I2I Transmission ID"));
        LogEntry."I2I Message" := CopyStr(MessageText, 1, MaxStrLen(LogEntry."I2I Message"));
        if RequestPayload <> '' then begin
            LogEntry."I2I Request Payload".CreateOutStream(OutStr, TextEncoding::UTF8);
            OutStr.WriteText(RequestPayload);
        end;
        if ResponsePayload <> '' then begin
            LogEntry."I2I Response Payload".CreateOutStream(OutStr, TextEncoding::UTF8);
            OutStr.WriteText(ResponsePayload);
        end;
        LogEntry.Modify(true);
    end;

    procedure HasTechnicalRetriesRemaining(EntryNo: Integer): Boolean
    var
        LogEntry: Record "I2I E-Invoice Log Entry";
        Setup: Record "I2I E-Invoice Setup";
    begin
        if not Setup.Get() then
            exit(false);
        LogEntry.Get(EntryNo);
        exit(LogEntry."I2I Attempt Count" <= Setup."I2I Max Technical Retries");
    end;

    procedure ResetDocumentForRetry(DocumentType: Enum "Sales Document Type"; DocumentNo: Code[20])
    var
        LogEntry: Record "I2I E-Invoice Log Entry";
        ResetEntry: Record "I2I E-Invoice Log Entry";
    begin
        LogEntry.SetRange("I2I Document Type", DocumentType);
        LogEntry.SetRange("I2I Document No.", DocumentNo);
        if LogEntry.FindLast() and (LogEntry."I2I Status" = LogEntry."I2I Status"::"In Progress") then begin
            LogEntry."I2I Event Type" := LogEntry."I2I Event Type"::"Technical Error";
            LogEntry."I2I Status" := LogEntry."I2I Status"::Error;
            LogEntry."I2I Message" := ResetInProgressMsg;
            LogEntry.Modify(true);
        end;

        // Init() keeps the primary key; clear it so AutoIncrement assigns a new Entry No.
        ResetEntry.Reset();
        ResetEntry.Init();
        ResetEntry."I2I Entry No." := 0;
        ResetEntry."I2I Document Type" := DocumentType;
        ResetEntry."I2I Document No." := DocumentNo;
        ResetEntry."I2I Event Type" := ResetEntry."I2I Event Type"::Reset;
        ResetEntry."I2I Status" := ResetEntry."I2I Status"::Open;
        ResetEntry."I2I Message" := ResetForRetryMsg;
        ResetEntry.Insert(true);
    end;

    // A status check result: Response Payload = the ASP status answer (JSON),
    // Report Payload = an optional report text (not filled by the ASP enriched API).
    procedure InsertStatusEntry(SendEntryNo: Integer; Status: Enum "I2I E-Invoice Status"; MessageText: Text; ResponseText: Text; InvoiceXml: Text): Integer
    var
        StatusEntry: Record "I2I E-Invoice Log Entry";
        OutStr: OutStream;
        EntryNo: Integer;
    begin
        if InvoiceXml <> '' then
            EntryNo := InsertReportEntry(SendEntryNo, Status, MessageText, InvoiceXml, '')
        else
            EntryNo := InsertReportEntry(SendEntryNo, Status, MessageText, '', '');
        StatusEntry.Get(EntryNo);
        StatusEntry."I2I Response Payload".CreateOutStream(OutStr, TextEncoding::UTF8);
        OutStr.WriteText(ResponseText);
        StatusEntry.Modify(true);
        exit(EntryNo);
    end;

    procedure InsertReportEntry(SendEntryNo: Integer; Status: Enum "I2I E-Invoice Status"; MessageText: Text; ReportText: Text; EventID: Text): Integer
    var
        SendEntry: Record "I2I E-Invoice Log Entry";
        ReportEntry: Record "I2I E-Invoice Log Entry";
        OutStr: OutStream;
    begin
        SendEntry.Get(SendEntryNo);

        // Init() keeps the primary key; clear it so AutoIncrement assigns a new Entry No.
        ReportEntry.Reset();
        ReportEntry.Init();
        ReportEntry."I2I Entry No." := 0;
        ReportEntry."I2I Document Type" := SendEntry."I2I Document Type";
        ReportEntry."I2I Document No." := SendEntry."I2I Document No.";
        ReportEntry."I2I Client Transmission ID" := SendEntry."I2I Client Transmission ID";
        ReportEntry."I2I Transmission ID" := SendEntry."I2I Transmission ID";
        ReportEntry."I2I Event Type" := ReportEntry."I2I Event Type"::"Report Received";
        ReportEntry."I2I Status" := Status;
        ReportEntry."I2I HTTP Status Code" := 200;
        ReportEntry."I2I Event ID" := CopyStr(EventID, 1, MaxStrLen(ReportEntry."I2I Event ID"));
        ReportEntry."I2I Message" := CopyStr(MessageText, 1, MaxStrLen(ReportEntry."I2I Message"));
        if ReportText <> '' then begin
            ReportEntry."I2I Report Payload".CreateOutStream(OutStr, TextEncoding::UTF8);
            OutStr.WriteText(ReportText);
        end;
        ReportEntry.Insert(true);
        exit(ReportEntry."I2I Entry No.");
    end;

    var
        ResetForRetryMsg: Label 'Document manually reset to Open for Job Queue processing.';
        ResetInProgressMsg: Label 'Previous in-progress attempt closed by a manual reset.';
}