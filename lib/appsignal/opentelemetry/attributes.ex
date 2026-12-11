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

  @int64 -9_223_372_036_854_775_808..9_223_372_036_854_775_807

  @doc """
  Converts a map of log metadata into OpenTelemetry attributes with string
  keys. Strings, booleans, floats and 64-bit integers stay as they are, and
  other integers become their digits. A map that is not a struct becomes a map
  of attributes, which the exporter sends as a key-value list and the
  collector flattens into dotted keys. Other atoms become strings, and other
  values their inspected form. It leaves out a value that is `nil`, and a key
  that is empty. Keys and strings that are not valid UTF-8 have the invalid
  bytes replaced.
  """
  @spec log(map()) :: %{optional(String.t()) => term()}
  def log(metadata) do
    Enum.reduce(metadata, %{}, fn {key, value}, attributes ->
      case {key(key), value} do
        {"", _value} -> attributes
        {_key, nil} -> attributes
        {key, value} -> Map.put(attributes, key, log_value(value))
      end
    end)
  end

  defp log_value(value) when is_binary(value), do: UTF8.replace_invalid(value)
  defp log_value(value) when is_boolean(value), do: value
  defp log_value(value) when is_float(value), do: value
  defp log_value(value) when is_integer(value) and value in @int64, do: value
  defp log_value(value) when is_integer(value), do: Integer.to_string(value)
  defp log_value(value) when is_atom(value), do: Atom.to_string(value)
  defp log_value(value) when is_map(value) and not is_struct(value), do: log(value)
  defp log_value(value), do: inspect(value)

  defp key(key) when is_binary(key), do: UTF8.replace_invalid(key)
  defp key(key) when is_atom(key), do: to_string(key)
  defp key(key), do: inspect(key)

  defp value(value) when is_binary(value), do: UTF8.replace_invalid(value)
  defp value(value) when is_atom(value), do: to_string(value)
  defp value(value) when is_integer(value), do: Integer.to_string(value)
  defp value(value) when is_float(value), do: Float.to_string(value)
  defp value(_value), do: nil
end
