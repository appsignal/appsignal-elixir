defmodule Appsignal.Utils.UTF8 do
  @moduledoc false

  @doc """
  Replaces each sequence of bytes in `string` that is not valid UTF-8 with the
  replacement character, U+FFFD.
  """
  @spec replace_invalid(binary()) :: String.t()
  def replace_invalid(string) do
    if String.valid?(string) do
      string
    else
      string
      |> String.chunk(:valid)
      |> Enum.map_join(fn chunk -> if String.valid?(chunk), do: chunk, else: "�" end)
    end
  end
end
