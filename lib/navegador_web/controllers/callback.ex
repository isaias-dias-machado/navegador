defmodule NavegadorWeb.Callback do
  @moduledoc """
  This module should monitor callbacks from ifthenpay:


  Callback example URL
  https://www.yoursite.com/callback.php?key=[ANTI_PHISHING_KEY]&orderId=[ORDER_ID]&amount=[AMOUNT]&requestId=[REQUEST_ID]&payment_datetime=[PAYMENT_DATETIME]

  The description of the replacements is as follows:


    [ANTI_PHISHING_KEY]: Will be replaced with the anti-phishing key that validates the authenticity of the transaction.
    [ORDER_ID]: Will be replaced with the unique order ID associated with the transaction.
    [AMOUNT]: Will be replaced with the total amount of the transaction.
    [REQUEST_ID]: Will be replaced with the request ID that initiated the payment.
    [PAYMENT_DATETIME]: Will be replaced with the date and time when the payment was made.

  https://www.yoursite.com/callback.php?key=your_anti_phishing_key&orderId=1887&amount=33.61&requestId=i2szvoUfPYBMWdSxqO3n&payment_datetime=03-01-2024 15:15:16

  Must be indempotent
  """
end
