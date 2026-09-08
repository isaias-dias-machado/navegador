# Navegador

## IFTHENPAY MB WAY

Set these environment variables before starting the application:

```sh
export IFTHENPAY_MBWAY_KEY="your-mb-way-key"
export IFTHENPAY_ANTI_PHISHING_KEY="your-anti-phishing-key"
export IFTHENPAY_BACKOFFICE_KEY="your-backoffice-key"
export CAMPAIGN_TARGET_CENTS="2500000"
export CAMPAIGN_END_DATE="2026-12-31"
```

Run `mix ecto.migrate` so the `donations` table exists. In the IFTHENPAY backoffice, ask for the
MB WAY callback to be activated with this URL template (replace the host with the production host):

```text
https://example.com/api/payments/ifthenpay?key=[ANTI_PHISHING_KEY]&orderId=[ORDER_ID]&amount=[AMOUNT]&requestId=[REQUEST_ID]&payment_datetime=[PAYMENT_DATETIME]
```

Every form submission is a separate donation attempt. The application stores an `unknown` intent
before sending the MB WAY request and never retries that request automatically. A successful
initialization response changes it to `pending`; ambiguous responses remain `unknown`. The donor
must only confirm each payment they intend to make in the MB WAY application.

The browser waits up to four seconds for the initialization result and then shows MB WAY guidance.
It does not poll this backend and the OrderId is not exposed as a public status token. Browser
timeouts and network failures are ambiguous: the donor should check MB WAY and may submit a new,
independent attempt if no request appears.

A callback marks a donation `paid` only after its anti-phishing key, OrderId, amount, merchant
account, and payment method match. RequestId is stored when available but is optional metadata and
is not required for identity. Callback HTTP 200 is sent only after `paid` is durable.

Completed payments are also reconciled at application startup and every six hours. Reconciliation
uses the filtered MB WAY payment list and assumes this small campaign remains below IFTHENPAY's
1,000-result limit for the configured merchant account.

`campaign_state.donated_external_cents` is included in the displayed total and defaults to zero.
It is intentionally read-only in this application; a future Telegram bot will update it.

The campaign overview reads its current totals once when the page loads. `CAMPAIGN_TARGET_CENTS`
is optional and defaults to 2,500,000 cents. `CAMPAIGN_END_DATE` uses `YYYY-MM-DD` and is required
in production. If the overview request fails, the sample values in the static HTML remain visible.
