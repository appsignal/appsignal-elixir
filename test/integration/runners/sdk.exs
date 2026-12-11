# Starts the test application, prints the mode AppSignal chose and the
# OpenTelemetry applications that are started, ends a span started through the
# OpenTelemetry API, adds to a counter through the OpenTelemetry metrics API
# and stops the VM. The test build of AppSignal reads whether its extension
# loaded from Appsignal.Test.Nif, which has to run first.
{:ok, _} = Appsignal.Test.Nif.start_link()
{:ok, _} = Application.ensure_all_started(:appsignal_test_app)

started =
  for {app, _description, _vsn} <- Application.started_applications(),
      app in [:opentelemetry, :opentelemetry_exporter, :opentelemetry_experimental],
      do: app

IO.puts("mode: #{Appsignal.OpenTelemetry.mode()}")
IO.puts("started: #{inspect(Enum.sort(started))}")

tracer = :opentelemetry.get_tracer(:appsignal_test_app)
:otel_span.end_span(:otel_tracer.start_span(tracer, "runner span", %{}))

scope = :opentelemetry.instrumentation_scope("appsignal_test_app", "0.0.0", :undefined)
meter = :otel_meter_provider.get_meter(scope)
:otel_meter.create_counter(meter, :runner_counter, %{})
:otel_counter.add(:otel_ctx.get_current(), meter, :runner_counter, 2, %{"tag" => "value"})

# Mix halts the VM when the script returns, without stopping its applications.
System.stop()
Process.sleep(:infinity)
