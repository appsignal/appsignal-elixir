defmodule Appsignal.OpenTelemetry do
  @moduledoc false

  alias Appsignal.{Config, Dependencies, IntegrationLogger, Transmitter}
  alias Appsignal.OpenTelemetry.{SDK, SDKWatcher}

  @version Mix.Project.config()[:version]
  @mode {__MODULE__, :mode}
  @nif Application.compile_env(:appsignal, :appsignal_nif, Appsignal.Nif)

  @spec mode() :: :agent | :collector
  def mode do
    :persistent_term.get(@mode, :agent)
  end

  @doc """
  Chooses the agent or the collector from `config`, and configures
  OpenTelemetry for the collector. The `:spans` and `:metrics` options replace
  the OTLP exporters with other `{module, config}` exporters.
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
    # The watcher takes any stop of the SDK for giving up.
    _ = Supervisor.terminate_child(Appsignal.Supervisor, SDKWatcher)
    _ = Supervisor.terminate_child(Appsignal.Supervisor, SDK)
    mode = start(config, exporters)
    _ = Supervisor.restart_child(Appsignal.Supervisor, SDK)
    _ = Supervisor.restart_child(Appsignal.Supervisor, SDKWatcher)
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

  defp start_sdk(config, exporters) do
    endpoint = String.trim(to_string(config[:collector_endpoint]))

    span_exporter =
      Keyword.get(exporters, :spans, {:opentelemetry_exporter, exporter_options(config)})

    metric_exporter =
      Keyword.get(exporters, :metrics, {:otel_exporter_metrics_otlp, exporter_options(config)})

    Application.put_env(:opentelemetry, :resource, resource(config))

    Application.put_env(:opentelemetry, :processors, [
      {:otel_batch_processor, %{exporter: span_exporter}}
    ])

    Application.put_env(:opentelemetry_experimental, :readers, [
      %{
        module: :otel_metric_reader,
        config: %{
          exporter: metric_exporter,
          export_interval_ms: 60_000,
          default_temporality_mapping: %{
            observable_gauge: :temporality_delta,
            updown_counter: :temporality_delta,
            histogram: :temporality_delta
          }
        }
      }
    ])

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

  defp resource(config) do
    [
      {"appsignal.config.name", config[:name]},
      {"appsignal.config.environment", config[:env]},
      {"appsignal.config.push_api_key", config[:push_api_key]},
      {"appsignal.config.revision", config[:revision]},
      {"appsignal.config.app_path", app_path()},
      {"appsignal.config.otp_app", config[:otp_app]},
      {"appsignal.config.language_integration", "elixir-#{@version}"},
      {"service.name", if(blank?(config[:service_name]), do: "app", else: config[:service_name])},
      {"host.name", hostname(config)},
      {"service.instance.id", instance_id()},
      {"process.pid", String.to_integer(System.pid())}
    ]
    |> Enum.reject(fn {_key, value} -> blank?(value) end)
    |> Map.new(fn
      {key, value} when is_atom(value) -> {key, Atom.to_string(value)}
      {key, value} -> {key, value}
    end)
  end

  defp app_path do
    case File.cwd() do
      {:ok, path} -> path
      {:error, _} -> nil
    end
  end

  defp hostname(config) do
    if blank?(config[:hostname]) do
      {:ok, hostname} = :inet.gethostname()
      List.to_string(hostname)
    else
      config[:hostname]
    end
  end

  # A version 4 UUID: random bits, with the version and variant fields set as
  # RFC 9562 lays them out.
  defp instance_id do
    <<random_a::48, _::4, random_b::12, _::2, random_c::62>> = :crypto.strong_rand_bytes(16)
    version = 4
    variant = 0b10
    uuid = <<random_a::48, version::4, random_b::12, variant::2, random_c::62>>

    <<a::binary-8, b::binary-4, c::binary-4, d::binary-4, e::binary-12>> =
      Base.encode16(uuid, case: :lower)

    Enum.join([a, b, c, d, e], "-")
  end

  defp exporter_options(config) do
    case proxy(config[:http_proxy]) do
      nil -> %{}
      proxy -> %{httpc_options: [proxy: {proxy, []}, https_proxy: {proxy, []}]}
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

  defp describe(:missing) do
    "the opentelemetry application, which appsignal_opentelemetry installs, " <>
      "cannot be loaded."
  end

  defp blank?(nil), do: true
  defp blank?(value), do: value |> to_string() |> String.trim() == ""
end
