defmodule Appsignal do
  @moduledoc """
  AppSignal for Elixir. Follow the [installation
  guide](https://docs.appsignal.com/elixir/installation.html) to install
  AppSignal into your Elixir app.

  This module contains the main AppSignal OTP application, as well as a few
  helper functions for sending metrics to AppSignal.
  """

  @os Application.compile_env(:appsignal, :os_internal, :os)
  @installation_report Application.compile_env(
                         :appsignal,
                         :appsignal_diagnose_installation_report,
                         Appsignal.Diagnose.InstallationReport
                       )

  use Application
  alias Appsignal.Config
  alias Appsignal.OpenTelemetry.Keeper
  @doc false
  def start(_type, _args) do
    import Supervisor.Spec, warn: false

    # An ETS table lives as long as the process that created it, and the
    # process that runs this callback lives as long as the application.
    Appsignal.Error.Reported.new()
    Appsignal.Metrics.new()

    initialize()
    configure_integrations()

    # The reloader stops last, after the OpenTelemetry branches it restarts,
    # and those stop after the processes that end spans and log lines. The
    # keeper stops before the branches it keeps, so it only sees a branch stop
    # when it fails. Finch stops after the check-in scheduler, which sends the
    # check-ins it holds as it stops.
    children =
      [Appsignal.Reloader] ++
        Appsignal.OpenTelemetry.Keeper.branches() ++
        [
          Appsignal.OpenTelemetry.Keeper,
          {Appsignal.Tracer, []},
          {Appsignal.Monitor, []},
          {Appsignal.Probes, []},
          {Appsignal.Transmitter, []},
          {Appsignal.CheckIn.Scheduler, []}
        ]

    result = Supervisor.start_link(children, strategy: :one_for_one, name: Appsignal.Supervisor)

    # Add our default system probes. It's important that this is called after
    # the Suportvisor has started. Otherwise the GenServer cannot register the
    # probe.
    add_default_probes()

    result
  end

  @doc false
  @spec configure_integrations() :: :ok
  def configure_integrations do
    active = Config.active?()

    integrations =
      [
        {Appsignal.Error.Backend, Config.error_backend_enabled?()},
        {Appsignal.Ecto, Config.instrument_ecto?()},
        {Appsignal.Finch, Config.instrument_finch?()},
        {Appsignal.Oban, Config.instrument_oban?()},
        {Appsignal.Tesla, Config.instrument_tesla?()},
        {Appsignal.Absinthe, Config.instrument_absinthe?()},
        {Appsignal.Broadway, Config.instrument_broadway?()}
      ] ++ phoenix_integrations()

    for {integration, enabled} <- integrations do
      if active and enabled, do: integration.attach(), else: integration.detach()
    end

    :ok
  end

  # Under a conflict, the loaded `Appsignal.Phoenix.EventHandler` can be the
  # one from `appsignal_phoenix` 2.x, which has no `detach/0`.
  defp phoenix_integrations do
    case Appsignal.Dependencies.conflicts() do
      :ok ->
        [
          {Appsignal.Phoenix.EventHandler, Config.instrument_phoenix?()},
          {Appsignal.Phoenix.LiveView.Integration, Config.instrument_phoenix_live_view?()}
        ]

      {:error, _} ->
        []
    end
  end

  # The application master calls `prep_stop/1`, stops AppSignal's supervisor,
  # then calls `stop/1`, all from the same process.
  @doc false
  def prep_stop(_state) do
    Enum.map(Keeper.branches(), &Keeper.monitor/1)
  end

  @doc false
  def stop(monitors) do
    Enum.each(monitors, &Keeper.warn_if_killed/1)
    Appsignal.IntegrationLogger.debug("AppSignal stopping.")
  end

  @doc false
  def config_change(_changed, _new, _removed) do
    # The application controller calls this, and a reload calls the
    # controller through `Application.put_env` in `Appsignal.Config`, so the
    # reload runs in `Appsignal.Reloader`, without this waiting for it.
    Appsignal.Reloader.reload()
  end

  @doc false
  @spec initialize() :: :ok
  def initialize do
    _ = Appsignal.OpenTelemetry.start(configure())
    :ok
  end

  @doc false
  def configure do
    case Appsignal.Dependencies.conflicts() do
      :ok ->
        initialize_extension()

      {:error, conflicts} ->
        _ = Config.initialize()
        Config.deactivate()
        Appsignal.Dependencies.log_conflicts(conflicts)
        %{}
    end
  end

  defp initialize_extension do
    case {Config.initialize(), Config.configured_as_active?()} do
      {_, false} ->
        Appsignal.IntegrationLogger.info("AppSignal disabled.")
        %{}

      {:ok, true} ->
        Appsignal.IntegrationLogger.debug("AppSignal starting.")
        Config.write_to_environment()
        Appsignal.Nif.start()

        if Appsignal.Nif.loaded?() do
          Appsignal.IntegrationLogger.debug("AppSignal started.")
        else
          log_nif_loading_error()
        end

        Config.config()

      {{:error, :invalid_config}, true} ->
        Appsignal.IntegrationLogger.warn(
          "No valid AppSignal configuration found, continuing with " <>
            "AppSignal metrics disabled.",
          stderr: true
        )

        %{}
    end
  end

  @doc false
  def add_default_probes do
    # This is a workaround for https://github.com/erlang/otp/issues/5425.
    :erlang.system_flag(:scheduler_wall_time, true)

    Appsignal.Probes.register(:erlang, &Appsignal.Probes.ErlangProbe.call/1)
  end

  @doc """
  Set a gauge for a measurement of a metric.
  """
  @spec set_gauge(String.t(), float | integer, map) :: :ok
  def set_gauge(key, value, tags \\ %{})

  def set_gauge(key, value, tags) when is_integer(value) do
    set_gauge(key, value + 0.0, tags)
  end

  def set_gauge(key, value, %{} = tags) when is_float(value) do
    case Appsignal.Metrics.name(key) do
      {:ok, key} -> Appsignal.Metrics.backend().set_gauge(key, value, tags)
      :error -> :ok
    end
  end

  @doc """
  Increment a counter of a metric.
  """
  @spec increment_counter(String.t(), number, map) :: :ok
  def increment_counter(key, count \\ 1, tags \\ %{})

  def increment_counter(key, count, %{} = tags) when is_number(count) do
    case Appsignal.Metrics.name(key) do
      {:ok, key} -> Appsignal.Metrics.backend().increment_counter(key, count + 0.0, tags)
      :error -> :ok
    end
  end

  @doc """
  Add a value to a distribution

  Use this to collect multiple data points that will be merged into a graph.
  """
  @spec add_distribution_value(String.t(), float | integer, map) :: :ok
  def add_distribution_value(key, value, tags \\ %{})

  def add_distribution_value(key, value, tags) when is_integer(value) do
    add_distribution_value(key, value + 0.0, tags)
  end

  def add_distribution_value(key, value, %{} = tags) when is_float(value) do
    case Appsignal.Metrics.name(key) do
      {:ok, key} -> Appsignal.Metrics.backend().add_distribution_value(key, value, tags)
      :error -> :ok
    end
  end

  defdelegate instrument(fun), to: Appsignal.Instrumentation
  defdelegate instrument(name, fun), to: Appsignal.Instrumentation
  defdelegate instrument(name, category, fun), to: Appsignal.Instrumentation
  defdelegate set_error(exception, stacktrace), to: Appsignal.Instrumentation
  defdelegate set_error(kind, reason, stacktrace), to: Appsignal.Instrumentation
  defdelegate send_error(exception, stacktrace), to: Appsignal.Instrumentation
  defdelegate send_error(kind, reason, stacktrace), to: Appsignal.Instrumentation
  defdelegate send_error(kind, reason, stacktrace, fun), to: Appsignal.Instrumentation

  @spec heartbeat(String.t()) :: :ok
  @deprecated "Use `Appsignal.CheckIn.cron/1` instead."
  defdelegate heartbeat(name), to: Appsignal.CheckIn, as: :cron

  @spec heartbeat(String.t(), (-> out)) :: out when out: var
  @deprecated "Use `Appsignal.CheckIn.cron/2` instead."
  defdelegate heartbeat(name, fun), to: Appsignal.CheckIn, as: :cron

  defp log_nif_loading_error do
    arch = parse_architecture(to_string(:erlang.system_info(:system_architecture)))
    {_, target_list} = @os.type()
    target = to_string(target_list)
    {install_arch, install_target} = fetch_installed_architecture_target()

    if arch == install_arch && target == install_target do
      Appsignal.IntegrationLogger.error(
        "AppSignal failed to load the extension. Please run the diagnose tool and email us at support@appsignal.com: https://docs.appsignal.com/elixir/command-line/diagnose.html\n",
        stderr: true
      )
    else
      Appsignal.IntegrationLogger.error(
        "The AppSignal NIF was installed for architecture '#{install_arch}-#{install_target}', but the current architecture is '#{arch}-#{target}'. Please reinstall the AppSignal package on the host the app is started: mix deps.compile appsignal --force",
        stderr: true
      )
    end
  end

  # Parse install report and fetch the architecture and target
  defp fetch_installed_architecture_target do
    case @installation_report.read_install() do
      {:ok, raw_report} ->
        case Jason.decode(raw_report) do
          {:ok, report} ->
            %{"build" => %{"architecture" => arch, "target" => target}} = report
            {parse_architecture(arch), target}

          {:error, reason} ->
            Appsignal.IntegrationLogger.error(
              "Failed to parse the AppSignal 'install.report' file: #{inspect(reason)}",
              stderr: true
            )

            {"unknown", "unknown"}
        end

      {:error, reason} ->
        Appsignal.IntegrationLogger.error(
          "Failed to read the AppSignal 'install.report' file: #{inspect(reason)}",
          stderr: true
        )

        {"unknown", "unknown"}
    end
  end

  # Transform `aarch64-apple-darwin21.3.0` to `aarch64`
  defp parse_architecture(arch_parts) do
    List.first(String.split(arch_parts, "-", parts: 2))
  end
end
