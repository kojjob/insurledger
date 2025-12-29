defmodule InsurLedger.PaymentRails.MtnMomo.Token do
  @moduledoc """
  Represents an MTN MoMo OAuth 2.0 access token.

  Tokens are issued per product (collection or disbursement) and have
  a limited lifetime (typically 3600 seconds).

  ## Fields

  - `access_token` - The bearer token for API authentication
  - `token_type` - Token type (always "Bearer")
  - `expires_in` - Token lifetime in seconds
  - `expires_at` - DateTime when token expires
  - `product` - The product this token is valid for (:collection or :disbursement)
  """

  @type t :: %__MODULE__{
          access_token: String.t() | nil,
          token_type: String.t(),
          expires_in: integer(),
          expires_at: DateTime.t() | nil,
          product: :collection | :disbursement | nil
        }

  defstruct [
    :access_token,
    :expires_at,
    :product,
    token_type: "Bearer",
    expires_in: 3600
  ]
end
