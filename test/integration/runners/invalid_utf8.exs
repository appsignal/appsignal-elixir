# Starts the test application with bytes that are not valid UTF-8 in every
# string option it sends to the collector, sends metrics with such bytes in
# their names and tags, and stops the VM. The test build of AppSignal reads
# whether its extension loaded from Appsignal.Test.Nif, which has to run first.
{:ok, _} = Appsignal.Test.Nif.start_link()

invalid = "caf" <> <<0xE9>>

# The runner sets these in the environment, which takes precedence over the
# application configuration.
System.delete_env("APPSIGNAL_APP_NAME")
System.delete_env("APPSIGNAL_APP_ENV")

Application.put_env(
  :appsignal,
  :config,
  Keyword.merge(Application.get_env(:appsignal, :config, []),
    name: invalid,
    env: invalid,
    revision: invalid,
    hostname: invalid,
    service_name: invalid,
    filter_attributes: [invalid],
    filter_parameters: [invalid],
    filter_session_data: [invalid],
    ignore_actions: [invalid],
    ignore_errors: [invalid],
    ignore_logs: [invalid],
    ignore_namespaces: [invalid],
    request_headers: ["accept", invalid],
    response_headers: ["content-type", invalid]
  )
)

{:ok, _} = Application.ensure_all_started(:appsignal_test_app)

IO.puts("mode: #{Appsignal.OpenTelemetry.mode()}")

Appsignal.increment_counter(invalid, 1, %{invalid => invalid})
Appsignal.increment_counter("invalid_utf8_counter", 1, %{invalid => invalid})
Appsignal.set_gauge("invalid_utf8_gauge", 1, %{invalid => invalid})
Appsignal.add_distribution_value("invalid_utf8_distribution", 1, %{invalid => invalid})

# Mix halts the VM when the script returns, without stopping its applications.
System.stop()
Process.sleep(:infinity)
