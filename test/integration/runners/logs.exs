# Starts the test application, logs a line through AppSignal's logger
# functions, and stops the VM. The test build of AppSignal reads whether its
# extension loaded from Appsignal.Test.Nif, which has to run first.
{:ok, _} = Appsignal.Test.Nif.start_link()
{:ok, _} = Application.ensure_all_started(:appsignal_test_app)

IO.puts("mode: #{Appsignal.OpenTelemetry.mode()}")

# Suspended, the process that sends the log lines every second sends this one
# only as the VM stops.
:ok = :sys.suspend(Appsignal.Logs.OpenTelemetry)
Appsignal.Logger.info("runner", "runner line", %{tag: "value"})

# Mix halts the VM when the script returns, without stopping its applications.
System.stop()
Process.sleep(:infinity)
