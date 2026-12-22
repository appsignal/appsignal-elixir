defmodule Appsignal.Utils.Chardata do
  @moduledoc false

  @replacement <<0xFFFD::utf8>>

  @doc """
  Converts chardata to a string, like `IO.chardata_to_string/1`, but replaces
  bytes and code points that are not valid with the replacement character,
  U+FFFD, instead of raising.
  """
  @spec to_valid_string(IO.chardata()) :: String.t()
  def to_valid_string(chardata) do
    case :unicode.characters_to_binary(chardata) do
      string when is_binary(string) ->
        string

      {_error_or_incomplete, valid, rest} ->
        valid <> (rest |> encode() |> IO.iodata_to_binary() |> replace_invalid())
    end
  end

  # Leaves binaries as they are, so that a character split over two binaries is
  # whole again once they are joined.
  defp encode(binary) when is_binary(binary), do: binary
  defp encode([]), do: []
  defp encode([head | tail]), do: [encode(head) | encode(tail)]

  defp encode(codepoint) when codepoint in 0..0xD7FF or codepoint in 0xE000..0x10FFFF,
    do: <<codepoint::utf8>>

  defp encode(codepoint) when is_integer(codepoint), do: @replacement

  defp replace_invalid(binary) do
    binary
    |> String.chunk(:valid)
    |> Enum.map_join(fn chunk -> if String.valid?(chunk), do: chunk, else: @replacement end)
  end
end
