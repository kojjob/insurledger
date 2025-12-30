defmodule InsurLedgerWeb.Api.ErrorJSON do
  @moduledoc """
  JSON error rendering for the Agent Mobile API.

  Provides consistent error response format for mobile app consumption:

  ```json
  {
    "success": false,
    "error": {
      "type": "error_type",
      "message": "Human readable message",
      "code": "ERROR_001"
    }
  }
  ```
  """

  @doc """
  Renders various error response templates.

  ## Supported templates:
  - `"error.json"` - Generic error with type, message, and optional code
  - `"validation_error.json"` - Validation errors from changeset
  - `"404.json"` - Resource not found error
  - `"500.json"` - Server error
  """
  def render(template, assigns)

  def render("error.json", %{error: error_type, message: message, code: code}) do
    %{
      success: false,
      error: %{
        type: to_string(error_type),
        message: message,
        code: code
      }
    }
  end

  def render("error.json", %{error: error_type, message: message}) do
    %{
      success: false,
      error: %{
        type: to_string(error_type),
        message: message,
        code: nil
      }
    }
  end

  def render("validation_error.json", %{changeset: changeset}) do
    errors =
      Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
        Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
          opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
        end)
      end)

    %{
      success: false,
      error: %{
        type: "validation_error",
        message: "Validation failed",
        code: "VALIDATION_001",
        details: errors
      }
    }
  end

  def render("error.json", %{message: message}) do
    %{
      success: false,
      error: %{
        type: "error",
        message: message,
        code: nil
      }
    }
  end

  def render("404.json", _assigns) do
    %{
      success: false,
      error: %{
        type: "not_found",
        message: "Resource not found",
        code: "NOT_FOUND_001"
      }
    }
  end

  def render("500.json", _assigns) do
    %{
      success: false,
      error: %{
        type: "server_error",
        message: "An internal error occurred. Please try again later.",
        code: "SERVER_001"
      }
    }
  end

  # Fallback for any other template
  def render(template, _assigns) do
    %{
      success: false,
      error: %{
        type: "error",
        message: Phoenix.Controller.status_message_from_template(template),
        code: nil
      }
    }
  end
end
