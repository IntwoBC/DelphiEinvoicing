enum 50219 "I2I E-Inv. Error Source"
{
    Extensible = true;

    value(0; "BC Check") { Caption = 'BC Check'; }
    // Errors returned by ASP (save / generate errors, Peppol, C3 and C5 MLS). Value name kept for upgrade.
    value(1; Complyance) { Caption = 'ASP'; }
}
