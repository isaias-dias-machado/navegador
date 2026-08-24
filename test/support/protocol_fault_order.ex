defmodule Navegador.ProtocolFaultOrder do
  @moduledoc false

  @type identity() :: %{
          required(:order_id) => String.t(),
          required(:amount) => pos_integer(),
          required(:currency) => String.t(),
          required(:merchant_account) => String.t(),
          required(:payment_method) => String.t()
        }
  @type callback_evidence() :: {identity(), boolean()}

  @type t() :: %__MODULE__{
          identity: identity(),
          local_state: Navegador.request_state() | nil,
          expected_state: Navegador.request_state() | nil,
          send_ready?: boolean(),
          request_in_flight?: boolean(),
          request_received?: boolean(),
          gateway_paid?: boolean(),
          initialization_response: Navegador.PaymentProtocol.evidence() | nil,
          callback_evidence: callback_evidence() | nil,
          pending_acknowledgement?: boolean(),
          callback_acknowledged?: boolean(),
          paid_transition_count: non_neg_integer()
        }

  @enforce_keys [:identity]
  defstruct identity: nil,
            local_state: nil,
            expected_state: nil,
            send_ready?: false,
            request_in_flight?: false,
            request_received?: false,
            gateway_paid?: false,
            initialization_response: nil,
            callback_evidence: nil,
            pending_acknowledgement?: false,
            callback_acknowledged?: false,
            paid_transition_count: 0
end
