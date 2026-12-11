defmodule Appsignal.OpenTelemetry.Attributes do
  @moduledoc false

  alias Appsignal.Utils.UTF8

  @doc """
  Converts a map of metric tags into OpenTelemetry attributes with string
  keys and string values, formatted as the agent formats tags: atoms as their
  names, `nil` as an empty string, and integers and floats as their digits.
  As the agent does, it leaves out a tag whose value is not a string, atom,
  integer or float, and a tag whose key is empty. Keys and strings that are
  not valid UTF-8 have the invalid bytes replaced, as the exporter drops a
  whole batch that has a key that is not UTF-8.
  """
  @spec tags(map()) :: %{optional(String.t()) => String.t()}
  def tags(tags) do
    Enum.reduce(tags, %{}, fn {key, value}, attributes ->
      case {key(key), value(value)} do
        {"", _value} -> attributes
        {_key, nil} -> attributes
        {key, value} -> Map.put(attributes, key, value)
      end
    end)
  end

  defp key(key) when is_binary(key), do: UTF8.replace_invalid(key)
  defp key(key) when is_atom(key), do: to_string(key)
  defp key(key), do: inspect(key)

  defp value(value) when is_binary(value), do: UTF8.replace_invalid(value)
  defp value(value) when is_atom(value), do: to_string(value)
  defp value(value) when is_integer(value), do: Integer.to_string(value)
  defp value(value) when is_float(value), do: Float.to_string(value)
  defp value(_value), do: nil
end
