defmodule AppsignalReleaseApp do
  @moduledoc """
  Once the release has booted, ends a span started through the OpenTelemetry
  API when AppSignal sends its data to a collector, and prints the mode
  AppSignal chose and whether the OpenTelemetry SDK runs.
  """

  use Application

  @opentelemetry [:opentelemetry, :otel_span, :otel_tracer]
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
        if mode == :collector, do: record_span()
        IO.puts("mode: #{mode}")
        IO.puts("sdk: #{if Process.whereis(:opentelemetry_sup), do: "running", else: "stopped"}")

      {_status, _provided} ->
        Process.sleep(10)
        report()
    end
  end

  defp record_span do
    tracer = :opentelemetry.get_tracer(:appsignal_release_app)
    :otel_span.end_span(:otel_tracer.start_span(tracer, "release span", %{}))
  end
end
