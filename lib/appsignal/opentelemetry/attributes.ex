defmodule Appsignal.OpenTelemetry.Attributes do
  @moduledoc false

  alias Appsignal.Utils.UTF8

  @int64 -9_223_372_036_854_775_808..9_223_372_036_854_775_807

  @doc """
  Converts a map of tags into OpenTelemetry attributes: string keys, and
  values that are strings, booleans, floats or 64-bit integers. Atoms become
  strings, and other values their inspected form. Keys and strings that are
  not valid UTF-8 have the invalid bytes replaced, as the exporter drops a
  whole batch that has a key that is not UTF-8.
  """
  @spec format(map()) :: %{optional(String.t()) => String.t() | boolean() | number()}
  def format(tags) do
    Map.new(tags, fn {key, value} -> {key(key), value(value)} end)
  end

  defp key(key) when is_binary(key), do: UTF8.replace_invalid(key)
  defp key(key) when is_atom(key), do: Atom.to_string(key)
  defp key(key), do: inspect(key)

  defp value(value) when is_binary(value), do: UTF8.replace_invalid(value)
  defp value(value) when is_boolean(value), do: value
  defp value(value) when is_float(value), do: value
  defp value(value) when is_integer(value) and value in @int64, do: value
  defp value(value) when is_atom(value), do: to_string(value)
  defp value(value), do: inspect(value)
end
