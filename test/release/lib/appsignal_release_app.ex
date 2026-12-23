defmodule AppsignalReleaseApp do
  @moduledoc """
  Once the release has booted, ends a span started through the OpenTelemetry
  API, adds to a counter through the OpenTelemetry metrics API and logs a line
  through AppSignal's logger functions when AppSignal sends its data to a
  collector, and prints the mode AppSignal chose and whether the OpenTelemetry
  SDK runs.
  """

  use Application

  @opentelemetry [
    :opentelemetry,
    :otel_counter,
    :otel_ctx,
    :otel_meter,
    :otel_meter_provider,
    :otel_span,
    :otel_tracer
  ]
  @compile {:no_warn_undefined, Enum.reject(@opentelemetry, &Code.ensure_loaded?/1)}

  @impl true
  def start(_type, _args) do
    {:ok, _pid} = Task.start(&report/0)
    Supervisor.start_link([], strategy: :one_for_one)
  end

  # The tests stop the release once it prints the mode, and the VM ignores a
  # SIGTERM that arrives early in its boot.
  defp report do
    case :init.get_status() do
      {:started, _status} ->
        mode = Appsignal.OpenTelemetry.mode()
        if mode == :collector, do: record()
        IO.puts("mode: #{mode}")
        IO.puts("sdk: #{if Process.whereis(:opentelemetry_sup), do: "running", else: "stopped"}")

      {_status, _provided} ->
        Process.sleep(10)
        report()
    end
  end

  defp record do
    tracer = :opentelemetry.get_tracer(:appsignal_release_app)
    :otel_span.end_span(:otel_tracer.start_span(tracer, "release span", %{}))

    scope = :opentelemetry.instrumentation_scope("appsignal_release_app", "0.0.0", :undefined)
    meter = :otel_meter_provider.get_meter(scope)
    :otel_meter.create_counter(meter, :release_counter, %{})
    :otel_counter.add(:otel_ctx.get_current(), meter, :release_counter, 1, %{})

    Appsignal.Logger.info("release", "release line")
  end
end
