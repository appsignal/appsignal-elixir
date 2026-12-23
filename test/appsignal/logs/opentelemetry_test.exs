defmodule Appsignal.Logs.OpenTelemetryTest do
  use ExUnit.Case
  import AppsignalTest.Utils, only: [capture_integration_log: 1, until: 2, with_config: 2]
  alias Appsignal.Logs.OpenTelemetry, as: Backend
  alias AppsignalTest.{CollectorMode, OTLP}

  @moduletag mode: :collector

  defmodule FailingExporter do
    def init(:error), do: {:error, :failure}
    def init(:raise), do: raise("failure")
  end

  # Logs a line as it sends each batch, as an app that keeps logging does.
  defmodule LoggingExporter do
    def init(pid), do: {:ok, pid}

    def export(pid, records) do
      send(pid, {:otel_log_records, records})
      Appsignal.Logs.OpenTelemetry.log(:info, "group", "logged while sending", %{}, :plaintext)
      :ok
    end

    def stop(_pid), do: :ok
  end

  defp restart_with(exporter) do
    :ok = Supervisor.terminate_child(Backend.Supervisor, Backend)
    Backend.configure(exporter)
    Supervisor.restart_child(Backend.Supervisor, Backend)
  end

  test "maps the levels to OpenTelemetry severities" do
    CollectorMode.start()
    Backend.log(:debug, "group", "message", %{}, :plaintext)
    Backend.log(:info, "group", "message", %{}, :plaintext)
    Backend.log(:notice, "group", "message", %{}, :plaintext)
    Backend.log(:warning, "group", "message", %{}, :plaintext)
    Backend.log(:warn, "group", "message", %{}, :plaintext)
    Backend.log(:error, "group", "message", %{}, :plaintext)
    Backend.log(:critical, "group", "message", %{}, :plaintext)
    Backend.log(:alert, "group", "message", %{}, :plaintext)
    Backend.log(:emergency, "group", "message", %{}, :plaintext)
    Backend.log(:rhubarb, "group", "message", %{}, :plaintext)

    assert [
             %{severity_number: :SEVERITY_NUMBER_DEBUG, severity_text: "DEBUG"},
             %{severity_number: :SEVERITY_NUMBER_INFO, severity_text: "INFO"},
             %{severity_number: :SEVERITY_NUMBER_INFO2, severity_text: "INFO2"},
             %{severity_number: :SEVERITY_NUMBER_WARN, severity_text: "WARN"},
             %{severity_number: :SEVERITY_NUMBER_WARN, severity_text: "WARN"},
             %{severity_number: :SEVERITY_NUMBER_ERROR, severity_text: "ERROR"},
             %{severity_number: :SEVERITY_NUMBER_ERROR2, severity_text: "ERROR2"},
             %{severity_number: :SEVERITY_NUMBER_ERROR3, severity_text: "ERROR3"},
             %{severity_number: :SEVERITY_NUMBER_FATAL, severity_text: "FATAL"},
             %{severity_number: :SEVERITY_NUMBER_INFO, severity_text: "INFO"}
           ] = CollectorMode.logs()
  end

  test "sends the group, the metadata, and the format by name or as autodetect" do
    CollectorMode.start()
    Backend.log(:info, "group", "message", %{key: "value", number: 1}, :plaintext)
    Backend.log(:info, "group", "message", %{}, :logfmt)
    Backend.log(:info, "group", "message", %{}, :json)
    Backend.log(:info, "group", "message", %{}, :autodetect)
    Backend.log(:info, "group", "message", %{}, :yaml)

    assert [plaintext, logfmt, json, autodetect, yaml] = CollectorMode.logs()

    assert OTLP.attributes(plaintext) == %{
             "appsignal.group" => "group",
             "appsignal.format" => "plaintext",
             "key" => "value",
             "number" => 1
           }

    assert OTLP.attributes(logfmt) == %{
             "appsignal.group" => "group",
             "appsignal.format" => "logfmt"
           }

    assert OTLP.attributes(json) == %{"appsignal.group" => "group", "appsignal.format" => "json"}

    assert OTLP.attributes(autodetect) == %{
             "appsignal.group" => "group",
             "appsignal.format" => "autodetect"
           }

    assert OTLP.attributes(yaml) == %{
             "appsignal.group" => "group",
             "appsignal.format" => "autodetect"
           }
  end

  test "sends the metadata as log attributes" do
    CollectorMode.start()

    Backend.log(
      :info,
      "group",
      "message",
      %{
        user: %{id: 1},
        none: nil,
        domain: [:elixir],
        mfa: {Logger, :info, 2},
        big: 9_223_372_036_854_775_808
      },
      :plaintext
    )

    assert [record] = CollectorMode.logs()

    assert OTLP.attributes(record) == %{
             "appsignal.group" => "group",
             "appsignal.format" => "plaintext",
             "user" => %{values: [%{key: "id", value: %{value: {:int_value, 1}}}]},
             "domain" => "[:elixir]",
             "mfa" => "{Logger, :info, 2}",
             "big" => "9223372036854775808"
           }
  end

  test "sends the message as it is" do
    CollectorMode.start()
    message = "  first line\n  second line, indented\r\n{\n  \"json\": true\n}\n"
    Backend.log(:info, "group", message, %{}, :plaintext)

    assert [%{body: %{value: {:string_value, ^message}}}] = CollectorMode.logs()
  end

  test "sends the time the line was logged" do
    CollectorMode.start()
    before = System.os_time(:nanosecond)
    Backend.log(:info, "group", "message", %{}, :plaintext)
    logged = System.os_time(:nanosecond)

    assert [%{time_unix_nano: time, observed_time_unix_nano: time}] = CollectorMode.logs()
    assert time in before..logged
  end

  test "replaces bytes that are not UTF-8" do
    CollectorMode.start()

    Backend.log(
      :info,
      <<"group", 0xFF>>,
      <<"message", 0xFF>>,
      %{<<"key", 0xFF>> => <<"value", 0xFF>>},
      :plaintext
    )

    assert [%{body: %{value: {:string_value, "message�"}}} = record] = CollectorMode.logs()

    assert OTLP.attributes(record) == %{
             "key�" => "value�",
             "appsignal.group" => "group�",
             "appsignal.format" => "plaintext"
           }
  end

  test "sends the trace and span of the current OpenTelemetry span" do
    CollectorMode.start()
    tracer = :opentelemetry.get_tracer(:appsignal_test)
    span_ctx = :otel_tracer.start_span(tracer, "span", %{})
    token = :otel_ctx.attach(:otel_tracer.set_current_span(:otel_ctx.get_current(), span_ctx))
    Backend.log(:info, "group", "in the span", %{}, :plaintext)
    :otel_ctx.detach(token)
    :otel_span.end_span(span_ctx)
    Backend.log(:info, "group", "outside the span", %{}, :plaintext)

    trace_id = <<:otel_span.trace_id(span_ctx)::128>>
    span_id = <<:otel_span.span_id(span_ctx)::64>>

    assert [
             %{trace_id: ^trace_id, span_id: ^span_id},
             %{trace_id: "", span_id: ""}
           ] = CollectorMode.logs()
  end

  test "sends nothing when AppSignal is not active" do
    CollectorMode.start()

    with_config(%{active: false}, fn ->
      Backend.log(:info, "group", "message", %{}, :plaintext)
    end)

    assert CollectorMode.logs() == []
  end

  test "sends the lines every second" do
    CollectorMode.start()
    Backend.log(:info, "group", "message", %{}, :plaintext)

    until(
      fn ->
        assert_received {:otel_log_records, [%{body: %{value: {:string_value, "message"}}}]}
      end,
      5_000
    )
  end

  test "sends the lines in batches of up to 512, in the order they were logged" do
    CollectorMode.start()
    :ok = :sys.suspend(Backend)
    for i <- 1..1100, do: Backend.log(:info, "group", "#{i}", %{}, :plaintext)
    :ok = :sys.resume(Backend)
    Backend.flush()

    assert_received {:otel_log_records, first}
    assert_received {:otel_log_records, second}
    assert_received {:otel_log_records, third}
    refute_received {:otel_log_records, _records}

    assert length(first) == 512
    assert [%{body: %{value: {:string_value, "1"}}} | _] = first
    assert %{body: %{value: {:string_value, "512"}}} = List.last(first)
    assert length(second) == 512
    assert [%{body: %{value: {:string_value, "513"}}} | _] = second
    assert %{body: %{value: {:string_value, "1024"}}} = List.last(second)
    assert length(third) == 76
    assert [%{body: %{value: {:string_value, "1025"}}} | _] = third
    assert %{body: %{value: {:string_value, "1100"}}} = List.last(third)
  end

  test "sends nothing when no lines are waiting" do
    CollectorMode.start()
    Backend.flush()

    refute_received {:otel_log_records, _records}
  end

  test "sends the lines held as an export starts, while lines keep being logged" do
    CollectorMode.start()
    restart_with({LoggingExporter, self()})
    Backend.log(:info, "group", "message", %{}, :plaintext)

    Task.await(Task.async(&Backend.flush/0), 1_000)

    assert [%{body: %{value: {:string_value, "message"}}} | _] = CollectorMode.logs()
    assert :ets.info(Backend.Records, :size) == 1
  end

  test "stops while lines keep being logged" do
    CollectorMode.start()
    restart_with({LoggingExporter, self()})
    Backend.log(:info, "group", "message", %{}, :plaintext)

    Task.await(
      Task.async(fn -> Supervisor.terminate_child(Backend.Supervisor, Backend) end),
      1_000
    )

    assert [%{body: %{value: {:string_value, "message"}}} | _] = CollectorMode.logs()
  end

  test "drops the lines logged while 2048 are waiting to be sent" do
    CollectorMode.start()
    :ok = :sys.suspend(Backend)
    for i <- 1..2050, do: Backend.log(:info, "group", "#{i}", %{}, :plaintext)

    log =
      capture_integration_log(fn ->
        :ok = :sys.resume(Backend)
        send(self(), {:records, CollectorMode.logs()})
      end)

    assert_received {:records, records}
    assert length(records) == 2048
    assert %{body: %{value: {:string_value, "2048"}}} = List.last(records)

    assert log =~
             "[WARNING] AppSignal dropped 2 log lines, because more than 2048 were " <>
               "waiting to be sent to the collector."
  end

  # The process sends the lines it holds every second, and only as it stops
  # while suspended.
  test "sends the lines it holds when OpenTelemetry stops" do
    CollectorMode.start()
    :ok = :sys.suspend(Backend)
    Backend.log(:info, "group", "message", %{}, :plaintext)
    CollectorMode.stop()

    assert [%{body: %{value: {:string_value, "message"}}}] = CollectorMode.logs()
  end

  test "drops the lines logged while it is not running" do
    CollectorMode.start()
    :ok = Supervisor.terminate_child(Backend.Supervisor, Backend)

    assert Backend.log(:info, "group", "message", %{}, :plaintext) == :ok
    assert Appsignal.OpenTelemetry.mode() == :collector
    assert CollectorMode.logs() == []
  end

  test "does not start when its exporter fails to start with an error" do
    CollectorMode.start()
    sdk = Process.whereis(Appsignal.OpenTelemetry.SDK)

    log =
      capture_integration_log(fn ->
        assert restart_with({FailingExporter, :error}) == {:ok, :undefined}
      end)

    assert log =~
             "[ERROR] AppSignal failed to start sending log lines to the collector: " <>
               ":failure. AppSignal drops the log lines it sends to the collector until " <>
               "it starts again."

    assert Backend.log(:info, "group", "message", %{}, :plaintext) == :ok
    assert Process.whereis(Appsignal.OpenTelemetry.SDK) == sdk
  end

  test "does not start when its exporter raises as it starts" do
    CollectorMode.start()
    sdk = Process.whereis(Appsignal.OpenTelemetry.SDK)

    log =
      capture_integration_log(fn ->
        assert restart_with({FailingExporter, :raise}) == {:ok, :undefined}
      end)

    assert log =~
             "[ERROR] AppSignal failed to start sending log lines to the collector: " <>
               "failure. AppSignal drops the log lines it sends to the collector until " <>
               "it starts again."

    assert Backend.log(:info, "group", "message", %{}, :plaintext) == :ok
    assert Process.whereis(Appsignal.OpenTelemetry.SDK) == sdk
  end
end
