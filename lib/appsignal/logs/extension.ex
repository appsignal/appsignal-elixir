defmodule Appsignal.Logs.Extension do
  @moduledoc false
  @behaviour Appsignal.Logs

  alias Appsignal.Utils.DataEncoder

  @nif Application.compile_env(:appsignal, :appsignal_nif, Appsignal.Nif)

  @impl true
  def log(level, group, message, metadata, format) do
    @nif.log(group, severity(level), format(format), message, DataEncoder.encode(metadata))
  end

  defp severity(:debug), do: 2
  defp severity(:info), do: 3
  defp severity(:notice), do: 4
  defp severity(:warn), do: 5
  defp severity(:warning), do: 5
  defp severity(:error), do: 6
  defp severity(:critical), do: 7
  defp severity(:alert), do: 8
  defp severity(:emergency), do: 9
  defp severity(_), do: 3

  defp format(:autodetect), do: 3
  defp format(:json), do: 2
  defp format(:logfmt), do: 1
  defp format(:plaintext), do: 0
  defp format(_), do: 3
end
