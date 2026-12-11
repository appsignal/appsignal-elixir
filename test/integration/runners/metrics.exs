# Starts the test application, sets a gauge, increments a counter and adds a
# distribution value through AppSignal's metric functions, and stops the VM.
# The test build of AppSignal reads whether its extension loaded from
# Appsignal.Test.Nif, which has to run first.
{:ok, _} = Appsignal.Test.Nif.start_link()
{:ok, _} = Application.ensure_all_started(:appsignal_test_app)

IO.puts("mode: #{Appsignal.OpenTelemetry.mode()}")

Appsignal.set_gauge("runner_gauge", 1.5, %{tag: "value"})
Appsignal.increment_counter("runner_counter", 2, %{tag: "value"})
Appsignal.add_distribution_value("runner_distribution", 0.25, %{tag: "value"})

# Mix halts the VM when the script returns, without stopping its applications.
System.stop()
Process.sleep(:infinity)
