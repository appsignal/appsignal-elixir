defmodule Appsignal.OpenTelemetry.SDK do
  @moduledoc false
  use Supervisor

  alias Appsignal.{IntegrationLogger, OpenTelemetry}

  @opentelemetry [:opentelemetry_app]
  @compile {:no_warn_undefined, Enum.reject(@opentelemetry, &Code.ensure_loaded?/1)}

  # A supervisor that gives up exits with `:shutdown`, which a transient child
  # leaves stopped without counting it as a restart, so the SDK giving up does
  # not use up the restarts of AppSignal's supervisor. The SDK exports the
  # spans it holds as it stops, within the five seconds its own supervisors
  # allow.
  def child_spec(_opts) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, []},
      type: :supervisor,
      restart: :transient,
      shutdown: :infinity
    }
  end

  # AppSignal's supervisor stops when a child fails to start, so an SDK that
  # fails to start is left stopped instead, for its keeper to start again.
  def start_link do
    case OpenTelemetry.mode() do
      :collector -> start_supervisor()
      :agent -> :ignore
    end
  end

  defp start_supervisor do
    case Supervisor.start_link(__MODULE__, nil, name: __MODULE__) do
      {:ok, sdk} -> {:ok, sdk}
      {:error, _reason} -> :ignore
    end
  end

  @impl true
  def init(nil) do
    children = [
      %{
        id: :opentelemetry,
        start: {__MODULE__, :start_opentelemetry, []},
        type: :supervisor,
        shutdown: :infinity
      },
      Supervisor.child_spec({Task, &watch_providers/0}, id: :providers, restart: :permanent)
    ]

    Supervisor.init(children, strategy: :rest_for_one, max_restarts: 3, max_seconds: 60)
  end

  @doc false
  def start_opentelemetry do
    case :opentelemetry_app.start(:normal, []) do
      {:ok, sdk} ->
        await_exporter()
        {:ok, sdk}

      {:error, reason} ->
        IntegrationLogger.error(
          "OpenTelemetry failed to start: #{inspect(reason)}. AppSignal drops " <>
            "the data it sends to the collector until it starts again.",
          stderr: true
        )

        {:error, reason}
    end
  end

  # OpenTelemetry adds its providers and span processors to supervisors after
  # starting them, so it runs on without them once one of these processes
  # restarts.
  defp watch_providers do
    watched =
      for {name, process, sdk} <- [
            {:otel_tracer_provider_global, "tracer provider", :opentelemetry_sup},
            {:otel_span_processor_sup_global, "span processors", :opentelemetry_sup}
          ],
          pid = Process.whereis(name),
          into: %{},
          do: {Process.monitor(pid), {process, sdk}}

    receive do
      {:DOWN, ref, :process, _pid, reason} ->
        {process, sdk} = Map.fetch!(watched, ref)

        IntegrationLogger.warn(
          "OpenTelemetry's #{process} stopped: #{inspect(reason)}. " <>
            "AppSignal restarts OpenTelemetry."
        )

        stop_supervisor(sdk)
    end

    Process.sleep(:infinity)
  end

  # The span processor sets up its exporter after it has started, which loads
  # the exporter's application through the application controller. Before OTP
  # 29 the controller answers no call while it stops an application, so a stop
  # of AppSignal before then leaves the processor waiting until its supervisor
  # kills it, five seconds later.
  defp await_exporter do
    _ = :sys.get_state(:otel_batch_processor_global)
    :ok
  catch
    :exit, _reason -> :ok
  end

  defp stop_supervisor(name) do
    case Process.whereis(name) do
      nil -> :ok
      pid -> Supervisor.stop(pid)
    end
  catch
    :exit, _reason -> :ok
  end
end
