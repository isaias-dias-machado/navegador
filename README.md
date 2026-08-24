# Navegador

To start your Phoenix server:

* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

Ready to run in production? Please [check our deployment guides](https://hexdocs.pm/phoenix/deployment.html).

## IFTHENPAY MB WAY

Set these environment variables before starting the application:

```sh
export IFTHENPAY_MBWAY_KEY="your-mb-way-key"
export IFTHENPAY_ANTI_PHISHING_KEY="your-anti-phishing-key"
```

Run `mix ecto.migrate` so the `donations` table exists. In the IFTHENPAY backoffice, ask for the
MB WAY callback to be activated with this URL template (replace the host with the production host):

```text
https://example.com/api/payments/ifthenpay?key=[ANTI_PHISHING_KEY]&orderId=[ORDER_ID]&amount=[AMOUNT]&requestId=[REQUEST_ID]&payment_datetime=[PAYMENT_DATETIME]
```

The application stores an accepted MB WAY request as `pending`; only a callback whose key, order,
amount, and request ID all match marks the donation as `paid`.

## Learn more

* Official website: https://www.phoenixframework.org/
* Guides: https://hexdocs.pm/phoenix/overview.html
* Docs: https://hexdocs.pm/phoenix
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix
