defmodule Appsignal.OpenTelemetry do
  @moduledoc false

  alias Appsignal.{Config, Dependencies, IntegrationLogger, Logs, Transmitter}
  alias Appsignal.OpenTelemetry.{Exporter, Keeper, Resource}

  @version Mix.Project.config()[:version]
  @mode {__MODULE__, :mode}
  @nif Application.compile_env(:appsignal, :appsignal_nif, Appsignal.Nif)

  @spec mode() :: :agent | :collector
  def mode do
    :persistent_term.get(@mode, :agent)
  end

  @doc """
  Chooses the agent or the collector from `config`, and configures
  OpenTelemetry for the collector. The `:spans`, `:metrics` and `:logs` options
  replace the OTLP exporters with other `{module, config}` exporters. A logs
  exporter is one that `Appsignal.Logs.OpenTelemetry.configure/1` takes.
  """
  @spec start(map(), keyword()) :: :agent | :collector
  def start(config \\ Config.config(), exporters \\ []) do
    mode =
      case detect(config) do
        :agent -> :agent
        :collector -> start_sdk(config, exporters)
        {:agent, reason} -> fall_back(reason)
      end

    :persistent_term.put(@mode, mode)
    mode
  end

  @doc """
  Stops OpenTelemetry in AppSignal's supervisor, chooses the agent or the
  collector with `start/2`, and starts OpenTelemetry again for the collector.
  """
  @spec restart(map(), keyword()) :: :agent | :collector
  def restart(config, exporters \\ []) do
    # The keeper takes any stop of a branch for a failure, and starts it again.
    _ = Supervisor.terminate_child(Appsignal.Supervisor, Keeper)

    Enum.each(Enum.reverse(Keeper.branches()), &Keeper.stop_branch/1)

    mode = start(config, exporters)
    Enum.each(Keeper.branches(), &Supervisor.restart_child(Appsignal.Supervisor, &1))
    _ = Supervisor.restart_child(Appsignal.Supervisor, Keeper)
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
          {@version, :loaded} -> logs_functions()
          {nil, _sdk} -> {:agent, :no_package}
          {@version, sdk} -> {:agent, sdk}
          {version, _sdk} -> {:agent, {:package_version, version}}
        end
    end
  end

  defp logs_functions do
    case Logs.OpenTelemetry.Exporter.missing() do
      [] -> :collector
      missing -> {:agent, {:missing, missing}}
    end
  end

  defp sdk do
    cond do
      List.keymember?(Application.started_applications(), :opentelemetry, 0) -> :started
      Dependencies.present?(:opentelemetry) -> :loaded
      true -> :missing
    end
  end

  defp start_sdk(config, exporters) do
    endpoint = String.trim(to_string(config[:collector_endpoint]))

    # The span exporter reads the environment of opentelemetry_exporter, and
    # the metric exporter that of opentelemetry_experimental.
    for app <- [:opentelemetry_exporter, :opentelemetry_experimental] do
      Application.put_env(app, :otlp_protocol, :http_protobuf)
      Application.put_env(app, :otlp_endpoint, endpoint)

      case Transmitter.ssl_options() do
        [] -> Application.delete_env(app, :ssl_options)
        options -> Application.put_env(app, :ssl_options, options)
      end
    end

    case Application.ensure_all_started(:opentelemetry_exporter) do
      {:ok, _} ->
        attributes = Resource.build(config)

        span_exporter =
          Keyword.get(exporters, :spans, {:opentelemetry_exporter, exporter_options(config)})

        metric_exporter =
          Keyword.get(
            exporters,
            :metrics,
            {:otel_exporter_metrics_otlp, exporter_options(config)}
          )

        Application.put_env(:opentelemetry, :processors, [
          {:otel_batch_processor, %{exporter: {Exporter, {span_exporter, attributes}}}}
        ])

        Application.put_env(:opentelemetry_experimental, :readers, [
          %{
            module: :otel_metric_reader,
            config: %{
              exporter: {Exporter, {metric_exporter, attributes}},
              export_interval_ms: 60_000,
              # The metrics SDK uses this mapping in place of its own, and
              # exports a kind missing from it as cumulative.
              default_temporality_mapping: %{
                counter: :temporality_delta,
                observable_counter: :temporality_delta,
                updown_counter: :temporality_delta,
                observable_updowncounter: :temporality_delta,
                histogram: :temporality_delta,
                observable_gauge: :temporality_cumulative
              }
            }
          }
        ])

        Logs.OpenTelemetry.configure(
          Keyword.get(
            exporters,
            :logs,
            {Logs.OpenTelemetry.Exporter,
             %{endpoint: endpoint, options: logs_exporter_options(config), attributes: attributes}}
          )
        )

        IntegrationLogger.debug("AppSignal is sending its data to the collector at #{endpoint}.")
        :collector

      {:error, reason} ->
        IntegrationLogger.error(
          "AppSignal is sending its data to the agent instead of the collector in " <>
            "the `collector_endpoint` option, because OpenTelemetry failed to " <>
            "start: #{inspect(reason)}",
          stderr: true
        )

        :agent
    end
  end

  defp exporter_options(config) do
    case proxy(config[:http_proxy]) do
      nil -> %{}
      proxy -> %{httpc_options: [proxy: {proxy, []}, https_proxy: {proxy, []}]}
    end
  end

  defp logs_exporter_options(config) do
    case Transmitter.ssl_options() do
      [] -> exporter_options(config)
      ssl_options -> Map.put(exporter_options(config), :ssl_options, ssl_options)
    end
  end

  defp proxy(url) do
    if blank?(url) do
      nil
    else
      case URI.parse(url) do
        %URI{host: host, port: port} when is_binary(host) and is_integer(port) ->
          {String.to_charlist(host), port}

        _ ->
          nil
      end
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

  defp describe({:missing, missing}) do
    functions = Enum.map_join(missing, ", ", fn {m, f, a} -> "#{m}:#{f}/#{a}" end)

    "the installed OpenTelemetry packages do not have #{functions}. Install " <>
      "the versions appsignal_opentelemetry #{@version} requires."
  end

  defp describe(:missing) do
    "the opentelemetry application, which appsignal_opentelemetry installs, " <>
      "cannot be loaded."
  end

  defp blank?(nil), do: true
  defp blank?(value), do: value |> to_string() |> String.trim() == ""
end
