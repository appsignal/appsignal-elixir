defmodule Appsignal.Utils.Hostname do
  @moduledoc false

  @inet Application.compile_env(:appsignal, :inet, :inet)
  @cache_key {__MODULE__, :hostname}

  def hostname do
    case Application.fetch_env(:appsignal, :config) do
      {:ok, %{hostname: hostname}} when is_binary(hostname) ->
        hostname

      _ ->
        cached_hostname()
    end
  end

  defp cached_hostname do
    case :persistent_term.get(@cache_key, nil) do
      nil ->
        {:ok, hostname} = @inet.gethostname()
        hostname = List.to_string(hostname)
        :persistent_term.put(@cache_key, hostname)
        hostname

      hostname ->
        hostname
    end
  end
end
