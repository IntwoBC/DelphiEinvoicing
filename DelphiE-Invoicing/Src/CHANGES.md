# UAE E-Invoicing – switch from Complyance to the ASP Tax Global (DPW) enriched API

Source: *3. DPW Enriched API Specification – E-invoice* (v1.0, 10 Mar 2026).
The extension no longer calls Complyance. The job queue, log, statuses, E-Invoice pages and the BC data checks are unchanged. Table field and enum value **names** from the Complyance version are kept so the upgrade does not lose data. Only their captions changed (for example `Complyance Document ID` is now captioned **ASP Reference ID**).

## How a document is sent now
1. **SEND job / Send Now**: BC builds the document payload (layout of the *E-Invoice Detail* response) and saves it in ASP (`POST {Save Path}`).
2. BC calls **Generate E-Invoice** `POST /enriched/v0.1/eInvoice/generate` with the `criterias` key. If Callback URL is set, it is sent in the `callback-URL` header. ASP answers `{ "referenceId" }`, which is stored as the Transmission ID / ASP Reference ID. Status = *In Progress*.
3. **REPORT job / Check Status Now** polls **Generate E-Invoice Status** `GET /enriched/v0.1/reference/status?referenceId=…`:
   - `YNS` / `IP`: wait.
   - `ER`: *Rejected*. The errors are listed on the E-Invoice.
   - `P` / `PE`: processed. From then on the job calls **E-Invoice Response** `POST /enriched/v0.1/eInvoice/response` to get the latest Peppol, C3 and C5 result.
4. Final status:
   | Result | E-Invoice status |
   |---|---|
   | `errors` on the document (PE) or ER | Rejected |
   | Peppol `pushStatus` = Failed, or C3 / C5 MLS code `RE` | Failed |
   | C5 MLS code `AP` / `AB` | Accepted |
   | Peppol Delivered / EmailDelivered | Accepted only when **Accept on Peppol Delivery** is on; otherwise wait for C5 |

## Changed objects
| Object | Change |
|---|---|
| Cod50209 API Client | Rewritten. `auth-token` header (no Bearer, no `new-api`). New procedures SaveDocument, GenerateEInvoice, GetReferenceStatus, DeleteEInvoice, GetEInvoiceResponse, GetEInvoiceDetail and ExportEInvoices. Reads ASP `errors[{type,code,message}]`. Base URL has no default and must be set. |
| Cod50100 JSON Builder | The save payload now uses the ASP Detail layout: entity key, returnPeriod (MYYYY), documentType INV/CR + documentTypePurpose 380/381, billFrom/billTo/shipTo, documentItems, documentPayments (UNTDID 4461 code), documentReferences for credit notes, and the AED totals. New BuildCriteriaJSON, GetEntityTIN and DateTimeText (`yyyy-MM-dd 00:00:00`, the same value in the payload and every criteria). |
| Cod50205 Doc. Processor | Save → Generate. Save or generate errors, or 400/409/422 = Rejected. 401/403/404 = Technical Error. 0/408/429/5xx = retried. |
| Cod50206 Report Job | Polls the reference status, then E-Invoice Response after P/PE. The final result is evaluated as in the table above. |
| Cod50213 Header Mgt. | New ParseASPResult, EvaluateASPResult, RecordStatusCheck (Peppol / C3 / C5 / ASP errors), DeleteInASP, ShowDetailFromASP and ParseASPDateTime. The E-Invoice snapshot is read from the new payload. |
| Cod50212 Data Helper | New GetPaymentMeansNumber (10/20/30/…) and GetVATExemptionCode (VAT Clause Code = VATEX code). |
| Cod50203 Validator | An exempt (E) line now needs a VAT Clause whose **Code** is the VATEX code. The Complyance Exemption Reason Code is no longer required. |
| Tab50203 Setup | New fields: 30 Skip Save, 32 Callback URL, 33 Entity TIN, 34 Accept on Peppol Delivery, 35 Transaction Type and 36 Document Purpose Code. Field 12 is now captioned Save Path and field 13 Generate Status Path. |
| Tab50205 E-Invoice Header | Captions: ASP Reference ID, ASP Status, Peppol Status, FTA (C5) Response Code / Description, Buyer (C3) Response Code, Peppol Transmission Date, E-Invoice Push Status, Peppol Document UUID, ASP Document Status. |
| Pag50216 Setup | Connection and Request values groups are rebuilt for ASP. The Complyance-only fields are hidden. |
| Pag50220 E-Invoice | New actions **Delete in ASP** (Delete E-Invoice API, only before generation) and **Show ASP Detail** (E-Invoice Detail API). The result group is now **ASP Result**. |
| Enums | Error Source value 1 is captioned "ASP". ASP enum has a new value 2 "ASP Tax Global". |
| Tooltips | Every remaining Complyance text in pages and page extensions now refers to ASP. |

## Setup before the first test
1. E-Invoice Setup: ASP = *ASP Tax Global*. Set the Environment, the **Base URL** (scheme + host from ASP) and the **Auth Token** for that environment.
2. Entity TIN: leave it blank to use the first 10 digits of the TRN, or enter the TIN registered in ASP.
3. Optional: set a Callback URL (it must be whitelisted by ASP). Turn on Accept on Peppol Delivery if you do not want to wait for C5.
4. VAT Posting Setup with category E or O: make sure the VAT Clause **Code** is the VATEX code.
5. Recreate the job queue entries if needed (SEND and REPORT are unchanged).
6. Post a test invoice and use **Send Now**. Read the result in Log Entries and on the E-Invoice (ASP Result).

## To confirm with ASP / DPW (not covered by the spec)
- **Save API**: the spec only covers Generate. BC posts the payload to `/enriched/v0.1/eInvoice/save` by default (change it with Save Path). Confirm the URL, whether the body is an array of documents in the Detail layout, and whether saving the same document twice updates it or is refused. If it is refused, use *Delete in ASP* before resending.
- What the P/PE answer of the reference status looks like exactly (array of documents vs. an object with a list). The parser accepts both, plus `response` / `result` / `data` / `documents` wrappers.
- The C3/C5 MLS code values (`C3MlsResponseCodes` / `C5MlsResponseCodes` enums). The code assumes AP/AB = accepted and RE = rejected.
- `transactionType` (default `NOR`) and `purpose` (e.g. `PEDEL`), and how the UAE modifiers (export, free zone, out of scope, continuous supply) and the registration type / issuing authority (sent as `schemes` and `additionalLegalInfo`) should be sent.
- The credit-note `noteReason` values (currently the BTAE-03 names such as SUPPLY_CANCELLED).
- Receiving the status callback in BC would need an API page or web service. It is not built; the REPORT job covers it.

## Update – automatic auth-token (DPW Authenticate API)
- E-Invoice Setup has new fields: **API Username**, **API Password** (masked, isolated storage per environment), **Client ID** / **Client Secret** (required, sent as the client-id / client-secret headers) and **Token Valid Until** (read-only).
- With all four values set (API Username, API Password, Client ID, Client Secret), BC calls `POST /enriched/v0.1/authenticate/token` itself and caches the token (about 360 minutes) per environment. It requests a new token 5 minutes before expiry. If ASP answers 401/403/AUTH0001, BC gets a new token once (`forceRefresh: true`) and repeats the call. The Authenticate API is limited to 100 calls a day in sandbox and 50 in production, and the cache keeps BC well below that.
- **Auth Token (manual)** is still available (under Show more) for a token pasted from Postman.
- **Test Connection** now checks: 1) Ping `GET /v0.1/ping` (204), 2) Authenticate (forceRefresh false), 3) Error Codes `GET /enriched/v0.1/error` with the token (read-only; a status check with a dummy reference ID made the DPW sandbox answer 500 GEN0001). Each failure message names the step and the URL called.
- Default Save Path corrected to `/enriched/v0.1/document/save` (confirmed in DPW's endpoint list).
- If only some of the four are filled, Test Connection and every send stop with a message naming the missing fields.
- New setup field **Token Path** (field 38). Blank = `/enriched/v0.1/authenticate/token`. Changing it clears the cached token.

## Update – Go-Live Date does not block STAGE / UAT
- **PROD:** unchanged. Only documents posted on or after the Go-Live Date are checked and sent, and Enabled requires a Go-Live Date.
- **STAGE / UAT:** the Go-Live Date is ignored everywhere (posting check, Open status after posting, SEND job, Send Now, E-Invoice actions). The optional Test Start Date limits the posting dates, and blank means every date. Enabled no longer needs any date.
- The rule "Test Start Date must be before Go-Live Date" was removed. Switching Environment to PROD still requires a Go-Live Date when Enabled is on and an empty Test Start Date.
- The SEND job only picks documents with status **Open**, so older documents posted before e-invoicing was enabled are not sent automatically.

## Update – customer fallback for buyer data
- Validation, the save payload and the E-Invoice snapshot now use the bill-to customer's values when the document (open or posted) has none:
  - VAT Registration No. (TRN): when it is blank or not a valid 15-digit TRN on the document
  - Registration Number: when blank on the document
  - Payment Method Code: when blank on the document
  - Bill-to County (emirate): when blank on the document and the country matches the customer's
- The document value still wins when it is filled and valid. Implemented in `Data Helper.ApplyCustomerFallbacks`, which is used by every document copy (posted invoice, posted credit memo, unposted document).

## Update – Save Documents in the DPW import format (Postman "2. Save Document - Import")
Fixes `GEN0008 Invalid request payload` (the body was built from the Detail response layout).
- **Body** is now `{ "data": [ { … } ] }` with **flat** party attributes: `billFromTaxRegNo`, `billFromLegalName`, `billFromEndpoint`, `billFromAddSchIDDetails`, `billFromLegalAgency`, `billFromStreetName` … `billTo*`, `shipTo*` / `partyShipToName`.
- Lines are in `items` (`classificationCodeDetails` with `codeList` / `classCode`, `lineAmountInAccCurrency`, seller item ID as `sellerIdentification`). Payment is in `paymentDetails` and `paymentTermDetails`. The credit-note reference is in `documentReferenceDetails`. The UAE modifiers are sent in `custom1` for reference.
- **autoPushOrGenerate**: setup field *Auto Push Or Generate* (field 39). Blank = `PEDEL`; legacy `EINV` is also sent as `PEDEL`. The separate Generate call is used only with *Skip Save*.
- **Status**: the reference status is read from `validationReport[].propertyErrors` (→ Rejected, each error linked to its line via `items[n]`), `dataReport[].eInv.errors` (→ Failed) and `dataReport[].peppol`. DPW answers P / PE / ER with **HTTP 400**, so the REPORT job now accepts an HTTP 400 body that has a `status`.
- The E-Invoice snapshot reads the new payload layout.

## Update – fixes for the first DPW validation report (invoice 103052, status PE)
Code fixes:
- `transactionTypeCode` (BTAE-02) is now sent from the **E-Invoicing Code** of the document's **Transaction Type** (Transaction Types page). When the document has no Transaction Type, or its code is empty, BC falls back to the 8 flags built from the document: 1 free trade zone, 2 deemed supply, 3 margin scheme, 4 summary, 5 continuous supply, 6 agent billing, 7 e-commerce, 8 exports.
- `totalLineNetAmount`, `invoiceTotalAmountWithoutTax` and `vatCategoryWiseTotal` are now sent. `vatCategoryWiseTotal` has one row per category and rate: taxCategoryCode, taxRate, taxableAmount, taxAmount, taxAmountInAccCurrency, taxExemptionReasonCode. These field names are assumed and must be confirmed by DPW.
- Prices, allowances and amounts are sent with 2 decimals (VAL0737).
- Phone numbers are sent with digits, + and - only (VAL0931).
- `billFromAddSchIDDetails` / `billToAddSchIDDetails` are no longer sent (VAL0026).
- The ship-to block is sent whenever a ship-to address is filled, including when it matches the bill-to address.
- Delete in ASP: VAL0288 ("Document does not exists in system") is now shown as "nothing to delete". Property-error lists are shown as readable text.
Still open with DPW: legalAgency.agencyID (Agency master), legalRegNo format, vatCategoryWiseTotal field names, shipToLocation value, sandbox test buyer TRN.
- `vatCategoryWiseTotal` rows now also carry `vatCategoryTaxableAmount` / `vatCategoryTaxAmount` (DPW's names, from VAL0001), plus `vatCategoryCode` / `vatCategoryRate`. The earlier names stay until DPW confirms the layout.

## Update – Copy Auth Token (STAGE / UAT)
- New action **Copy Auth Token** on E-Invoice Setup. It is enabled only outside PROD. It gets the current token (cached; a new one only when it is missing or about to expire) and shows it in the viewer page to copy with Ctrl+A, Ctrl+C, because BC cannot write to the clipboard.
- The payload viewer (page 50218) has a new procedure `SetCaptions` to show its own page and field captions.

## Update – legal registration, agency and totals as in the DPW sample invoice
- `billFromLegalRegNo` = `0235-<TIN>` from the Company Information Peppol ID (fallback: first 10 digits of the TRN). This fixes VAL0315.
- `billFromLegalAgency` = `[{ "agencyID": Registration Type (TL / EID / PAS / CD), "agencyName": issuing authority }]`. This fixes VAL1256.
- Buyer: `billToEndpoint` comes from the customer's Peppol ID when *Peppol ID available* is on, otherwise from the Company Information Domestic / Exports Peppol ID (unchanged). Only with the customer's own Peppol ID are `billToLegalRegNo` and `billToIdentifier` sent as `0235-<TIN>`, together with `billToLegalAgency` (agencyID = customer Registration Type). With the predefined 99000000xx endpoints these are not required (IBR-149-AE). This fixes VAL0315 and VAL1255.
- New `invoiceTotalTaxAmount` (IBT-110). `items[].lineAmountInAccCurrency` now includes VAT.
- `vatCategoryWiseTotal` now uses only DPW's names: vatCategoryTaxableAmount, vatCategoryTaxAmount, vatCategoryCode, vatCategoryRate (and vatExemptionReason for E / O). Line items retain `taxExemptionReasonCode`.
- Validator: Registration No. (Company Information) and Registration Number (customer) are no longer required, because IBT-030 / IBT-047 now come from the Peppol ID.
- Status parsing: the MLS results are read from `peppolMls` (buyer C3) and `taxAuthorityMls` (FTA C5), the names in the DPW reference status, as well as `C3Mls` / `C5Mls`. The e-invoice push status is read from `eInv.pushStatus`.

## Update – DPW payload validation corrections
- The `invoiceTotalTaxAmount` and `totalTaxAmountInAccCurrency` fields are always sent, including as zero for fully exempt invoices.
- VAT category totals use `vatExemptionReason`; line-level exemption reasons remain `taxExemptionReasonCode`.
- Address line breaks are removed from street names, with subsequent address text moved to the additional street name. Country subdivision uses the Emirate for UAE addresses and the city for other countries.

## Update – omit VAT rate and amount for exempt / out-of-scope lines
- Items and VAT category totals no longer include tax-rate or tax-amount properties for categories E and O. Those properties are omitted rather than sent as zero; taxable amounts and line totals remain included.

## Update – select a reason code before posting a credit memo
- When an in-scope credit memo has no valid Credit Note Reason mapping, posting opens the Reason Codes lookup filtered to configured mappings. The selected reason code is assigned before validation and posting; cancelling the lookup stops posting.

## Update – make County optional outside the UAE
- County (emirate) is required and validated as an emirate only when the related country resolves to AE. Buyer and ship-to County values remain optional for other countries; any provided County can still be sent as the address subdivision.

## Update – Ship-to subdivision for domestic documents
- The ship-to subdivision (`ShipToCountrySubdivision`, IBT-079) now flows for domestic documents as well as exports.
  - Ship-to country UAE: the emirate (County) – from the document's Ship-to County, else the Ship-to Address card (when a Ship-to Code is used), else the Sell-to Customer card.
  - Any other ship-to country: the Ship-to City.
- A blank Ship-to Country/Region Code is treated as a domestic address (the company's country, AE by default), so `ShipToCountry` and the emirate are sent instead of a blank country and the city.
- The fallback to the Ship-to Address / customer card compares countries by ISO code, so a blank country on the card and `AE` on the document (or the other way round) no longer stop the emirate from being found.
- Validator: a domestic document with a UAE ship-to address and no Ship-to emirate now gets an IBT-079 error, and a ship-to emirate that isn't AUH, DXB, SHJ, AJM, UAQ, RAK or FUJ is rejected (domestic and export).

## Update – credit memo ship-to same as the invoice
- BC replaces the Ship-to address of a credit memo / return order with the company's (or location's) address, so `ShipToCountrySubdivision` and the other `ShipTo*` values differed from the invoice, or were missing.
- Validation, the save payload and the E-Invoice snapshot now use the ship-to address of the original invoice (Applies-to Doc. Type = Invoice, Applies-to Doc. No.). The credit memo in BC is not changed.
- Without an original invoice (for example a volume discount) the credit memo's own ship-to is used, as before.

## Update – noteReason from the Reason Code
- `noteReason` (BTAE-03) now sends the **Code** of the credit memo's Reason Code (DL8.61.1.A to DL8.61.1.E, VD) instead of the Credit Note Reason name cut to 10 characters. Credit Note Reason on the Reason Codes page is still required: it filters the reason lookup and identifies volume discounts.
