defmodule Navegador do
  @moduledoc """
  * Req dependency used for requests.
  * Reconciliation functions are called via a reconciliation GenServer.
  * Amounts are expressed in cents in the core (transformed upon request send/receival)

  I can't guarantee atomicity between the gatway and my backend. If you check
  the ifthenpay API you can see that there is no way to reconcile pending requests.
  OrderId is the only payment identification I care about since I may not get
  RequestId in the case where the reply to the POST request may be lost.

  This module works against the following API:

  curl https://api.ifthenpay.com/spg/payment/mbway \
    --request POST \
    --header 'Content-Type: application/json' \
    --data '{
    "mbWayKey": "MBWAY_KEY",
    "orderId": "1887",
    "amount": "10.99",
    "mobileNumber": "351#912345678",
    "description": "Donation O Navegador"
  }'

  Below the response codes you can get when checking payment status:
  values

  000 - Request initialized successfully (pending acceptance).
  100 - The initialization request could not be completed. You can try again.
  122 - Transaction declined to the user.
  999 - Error on initializing the request. You can try again.

  List of payments:

  https://www.ifthenpay.com/docs/en/api/list-of-payments-rest/#tag/list-of-payments

  curl https://api.ifthenpay.com/v2/payments/read \
  --request POST \
  --header 'Content-Type: application/json' \
  --data '{
  "boKey": "BACKOFFICE_KEY",
  "entity": null,
  "subEntity": null,
  "reference": null,
  "orderId": null,
  "amount": null,
  "requestId": null,
  "dateStart": "21-10-2024 00:00:00",
  "dateEnd": "21-10-2024 00:00:00",
  "procDateStart": 20241021,
  "procDateEnd": 20241021
  }'

  Example response:
  ```json
  {
  "message": "OK",
  "status": 200,
  "payments": [
    {
      "amount": 22750,
      "entity": "MB",
      "fee": 0.86,
      "netAmount": 22749.14,
      "orderId": "000017273",
      "paymentDate": "21-10-2024 15:41:00",
      "procDate": "20241021",
      "reference": "007875810",
      "requestId": "wIh3HzFByfmj75Adl98x",
      "subEntity": "XXX-000000",
      "terminal": "5-0000000000-CAIXA GERAL DE "
    }
  ]}
  ```
  """

  @type validation_result() :: {:error, :bad_phone_number} | {:error, :bad_amount}

  @type create_donation_result() ::
          :ok
          | {:error, :declined}
          | {:error, :rate_limit_hit}
          | validation_result()

  @doc """
    * phone numbers are strings with 9 digits and need to be converted into 351#123456789
    * amount are euros expressed in cents.

    We need 4 user facing messages:
    * bad phone number
    * bad amount
    * redirect into success page "Payments are made after confirmation in the app. Check the
    MBWay app. Feel free to retry if it hasn't arrived, you will be
    charged after confirmation in the app, only confirm once if you intend to donate once."
    * payment declined.
  """
  @spec(
    create_donation_result(phone_number, amount, ip) :: create_donation_result()
    when phone_number :: integer,
    amount :: integer,
    ip :: tuple()
  )
  def create_donation(phone_number, amount, ip) do
    with :ok <- validate_phone_number(phone_number),
         :ok <- validate_amount(amount),
         # Use ETS storage
         :ok <- validate_rate_limit(ip) do
      phone_number = normalize_phone(phone_number)

      # attributes order_id atomically so no repeated order_ids, database failure should raise error.
      request_payload = create_and_persist_initialized_request(phone_number, amount)

      case send_to_ifthenpay(request_payload) do
        :timeout ->
          :ok

        :declined ->
          update_persisted_request_state_declined()
          {:error, :declined}

        reply ->
          update_persisted_request(reply)
          :ok
      end
    end
  end

  @doc """
  * Requests can be in `initialized` state which means that they could either have been
  dropped or processed.

  * Callbacks can get dropped by the network so requests in `pending` state
  might have to become `paid`.

  This function can only transition requests into `paid` state.

  Genserver calls every hour.

  Must be idempotent
  """
  def reconcile() do
    source_of_truth_list = get_ifthenpay_list_of_payments()
    reconcile_database(source_of_truth_list)
  end

  @doc """
  Returns the sum of all requests with status `paid` summed with a
  `donated_external` ammount that is updated manually
  """
  def get_total_amount_donated() do
  end

  @doc """
  Updates the `donated_external` database field
  """
  def update_donated_external() do
  end
end
