defmodule Appsignal.OpenTelemetry do
  @moduledoc false

  alias Appsignal.{Config, Dependencies, IntegrationLogger}

  @version Mix.Project.config()[:version]
  @mode {__MODULE__, :mode}
  @nif Application.compile_env(:appsignal, :appsignal_nif, Appsignal.Nif)

  @spec mode() :: :agent | :collector
  def mode do
    :persistent_term.get(@mode, :agent)
  end

  @spec start(map()) :: :agent | :collector
  def start(config \\ Config.config()) do
    mode =
      case detect(config) do
        :agent -> :agent
        :collector -> :collector
        {:agent, reason} -> fall_back(reason)
      end

    :persistent_term.put(@mode, mode)
    mode
  end

  defp detect(config) do
    cond do
      blank?(config[:collector_endpoint]) ->
        :agent

      not @nif.loaded?() ->
        {:agent, :no_extension}

      true ->
        case {Dependencies.version(:appsignal_opentelemetry), sdk()} do
          {@version, :loaded} -> :collector
          {nil, _sdk} -> {:agent, :no_package}
          {@version, sdk} -> {:agent, sdk}
          {version, _sdk} -> {:agent, {:package_version, version}}
        end
    end
  end

  defp sdk do
    cond do
      List.keymember?(Application.started_applications(), :opentelemetry, 0) -> :started
      Dependencies.present?(:opentelemetry) -> :loaded
      true -> :missing
    end
  end

  defp fall_back(reason) do
    IntegrationLogger.warn(
      "AppSignal is sending its data to the agent instead of the collector in " <>
        "the `collector_endpoint` option, because #{describe(reason)}",
      stderr: true
    )

    :agent
  end

  defp describe(:no_extension) do
    "the AppSignal extension is not loaded."
  end

  defp describe(:no_package) do
    "the appsignal_opentelemetry package is not installed. Add " <>
      "appsignal_opentelemetry #{@version} to the dependencies in your mix.exs file."
  end

  defp describe({:package_version, version}) do
    "appsignal_opentelemetry #{version} is installed, which does not match " <>
      "appsignal #{@version}. Install appsignal_opentelemetry #{@version}."
  end

  defp describe(:started) do
    "OpenTelemetry was started before AppSignal. AppSignal configures and starts " <>
      "OpenTelemetry itself, and does not run alongside other OpenTelemetry " <>
      "configuration. Remove opentelemetry from the dependencies in your mix.exs " <>
      "file: appsignal_opentelemetry installs it."
  end

  defp describe(:missing) do
    "the opentelemetry application, which appsignal_opentelemetry installs, " <>
      "cannot be loaded."
  end

  defp blank?(nil), do: true
  defp blank?(value), do: value |> to_string() |> String.trim() == ""
end
