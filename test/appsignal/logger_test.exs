defmodule Appsignal.LoggerTest do
  use ExUnit.Case
  use AppsignalTest.Modes
  alias Appsignal.{Logger, Test}
  alias AppsignalTest.OTLP

  setup do
    start_supervised(Test.Nif)
    :ok
  end

  test_in_both_modes "log/5 and the level functions return :ok" do
    assert Logger.log(:info, "app", "message", %{some: "metadata"}) == :ok
    assert Logger.log(:info, "app", "message", %{}, :json) == :ok
    assert Logger.info("app", "message", %{some: "metadata"}) == :ok
    assert Logger.info("app", "message", :logfmt) == :ok
  end

  describe "log/5 sends the right severity" do
    defp log_with_each_level do
      metadata = %{some: "metadata"}

      Logger.log(:debug, "app", "This is a debug", metadata)
      Logger.log(:info, "app", "This is an info", metadata)
      Logger.log(:notice, "app", "This is a notice", metadata)
      Logger.log(:warning, "app", "This is a warning", metadata)
      Logger.log(:warn, "app", "This is a warn", metadata)
      Logger.log(:error, "app", "This is an error", metadata)
      Logger.log(:critical, "app", "This is a critical", metadata)
      Logger.log(:alert, "app", "This is an alert", metadata)
      Logger.log(:emergency, "app", "This is an emergency", metadata)
      Logger.log(:rhubarb, "app", "This is a... rhubarb?", metadata)
    end

    test "in agent mode" do
      AgentMode.start()
      log_with_each_level()

      assert [
               {"app", 2, 3, "This is a debug", _},
               {"app", 3, 3, "This is an info", _},
               {"app", 4, 3, "This is a notice", _},
               {"app", 5, 3, "This is a warning", _},
               {"app", 5, 3, "This is a warn", _},
               {"app", 6, 3, "This is an error", _},
               {"app", 7, 3, "This is a critical", _},
               {"app", 8, 3, "This is an alert", _},
               {"app", 9, 3, "This is an emergency", _},
               {"app", 3, 3, "This is a... rhubarb?", _}
             ] = Enum.reverse(Test.Nif.get!(:log))
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log_with_each_level()

      assert [
               %{severity_text: "DEBUG", body: %{value: {:string_value, "This is a debug"}}},
               %{severity_text: "INFO", body: %{value: {:string_value, "This is an info"}}},
               %{severity_text: "INFO2", body: %{value: {:string_value, "This is a notice"}}},
               %{severity_text: "WARN", body: %{value: {:string_value, "This is a warning"}}},
               %{severity_text: "WARN", body: %{value: {:string_value, "This is a warn"}}},
               %{severity_text: "ERROR", body: %{value: {:string_value, "This is an error"}}},
               %{severity_text: "ERROR2", body: %{value: {:string_value, "This is a critical"}}},
               %{severity_text: "ERROR3", body: %{value: {:string_value, "This is an alert"}}},
               %{severity_text: "FATAL", body: %{value: {:string_value, "This is an emergency"}}},
               %{severity_text: "INFO", body: %{value: {:string_value, "This is a... rhubarb?"}}}
             ] = CollectorMode.logs()
    end
  end

  describe "log/5 sends the right format" do
    defp log_with_each_format do
      metadata = %{some: "metadata"}

      Logger.log(:debug, "app", "Hi this is plaintext", metadata)
      Logger.log(:debug, "app", "Hi this is also plaintext", %{}, :plaintext)
      Logger.log(:debug, "app", "msg=\"Hi\" this=logfmt", %{}, :logfmt)
      Logger.log(:debug, "app", "{\"msg\":\"Hi\",\"this\":\"json\"", %{}, :json)
      Logger.log(:debug, "app", "{\"msg\":\"Hi\",\"this\":\"json\"", %{}, :autodetect)
    end

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      log_with_each_format()

      assert [
               {"app", 2, 3, "Hi this is plaintext", {:ok, ~c({"some":"metadata"})}},
               {"app", 2, 0, "Hi this is also plaintext", {:ok, ~c"{}"}},
               {"app", 2, 1, "msg=\"Hi\" this=logfmt", {:ok, ~c"{}"}},
               {"app", 2, 2, "{\"msg\":\"Hi\",\"this\":\"json\"", {:ok, ~c"{}"}},
               {"app", 2, 3, "{\"msg\":\"Hi\",\"this\":\"json\"", {:ok, ~c"{}"}}
             ] = Enum.reverse(Test.Nif.get!(:log))
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log_with_each_format()

      assert [
               %{body: %{value: {:string_value, "Hi this is plaintext"}}} = unset,
               %{body: %{value: {:string_value, "Hi this is also plaintext"}}} = plaintext,
               %{body: %{value: {:string_value, "msg=\"Hi\" this=logfmt"}}} = logfmt,
               %{body: %{value: {:string_value, "{\"msg\":\"Hi\",\"this\":\"json\""}}} = json,
               %{body: %{value: {:string_value, "{\"msg\":\"Hi\",\"this\":\"json\""}}} =
                 autodetect
             ] = CollectorMode.logs()

      assert OTLP.attributes(unset) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect",
               "some" => "metadata"
             }

      assert OTLP.attributes(plaintext) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "plaintext"
             }

      assert OTLP.attributes(logfmt) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "logfmt"
             }

      assert OTLP.attributes(json) == %{"appsignal.group" => "app", "appsignal.format" => "json"}

      assert OTLP.attributes(autodetect) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect"
             }
    end
  end

  describe "debug/3 sends the debug log call" do
    defp log_debug_lines do
      metadata = %{some: "metadata"}

      Logger.debug("app", "This is a debug", metadata)
      Logger.debug("app", "This is a debug", :plaintext)
      Logger.debug("app", "this=debug", :logfmt)
      Logger.debug("app", "{\"this\":\"debug\"}", :json)
      Logger.debug("app", "{\"this\":\"debug\"}", :autodetect)
    end

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      log_debug_lines()

      assert [
               {"app", 2, 3, "This is a debug", {:ok, ~c({"some":"metadata"})}},
               {"app", 2, 0, "This is a debug", {:ok, ~c"{}"}},
               {"app", 2, 1, "this=debug", {:ok, ~c"{}"}},
               {"app", 2, 2, "{\"this\":\"debug\"}", {:ok, ~c"{}"}},
               {"app", 2, 3, "{\"this\":\"debug\"}", {:ok, ~c"{}"}}
             ] = Enum.reverse(Test.Nif.get!(:log))
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log_debug_lines()

      assert [
               %{severity_text: "DEBUG", body: %{value: {:string_value, "This is a debug"}}} =
                 with_metadata,
               %{severity_text: "DEBUG", body: %{value: {:string_value, "This is a debug"}}} =
                 plaintext,
               %{severity_text: "DEBUG", body: %{value: {:string_value, "this=debug"}}} = logfmt,
               %{severity_text: "DEBUG", body: %{value: {:string_value, "{\"this\":\"debug\"}"}}} =
                 json,
               %{severity_text: "DEBUG", body: %{value: {:string_value, "{\"this\":\"debug\"}"}}} =
                 autodetect
             ] = CollectorMode.logs()

      assert OTLP.attributes(with_metadata) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect",
               "some" => "metadata"
             }

      assert OTLP.attributes(plaintext) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "plaintext"
             }

      assert OTLP.attributes(logfmt) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "logfmt"
             }

      assert OTLP.attributes(json) == %{"appsignal.group" => "app", "appsignal.format" => "json"}

      assert OTLP.attributes(autodetect) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect"
             }
    end
  end

  describe "info/3 sends the info log call" do
    defp log_info_lines do
      metadata = %{some: "metadata"}

      Logger.info("app", "This is an info", metadata)
      Logger.info("app", "This is an info", :plaintext)
      Logger.info("app", "this=info", :logfmt)
      Logger.info("app", "{\"this\":\"info\"}", :json)
      Logger.info("app", "{\"this\":\"info\"}", :autodetect)
    end

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      log_info_lines()

      assert [
               {"app", 3, 3, "This is an info", {:ok, ~c({"some":"metadata"})}},
               {"app", 3, 0, "This is an info", {:ok, ~c"{}"}},
               {"app", 3, 1, "this=info", {:ok, ~c"{}"}},
               {"app", 3, 2, "{\"this\":\"info\"}", {:ok, ~c"{}"}},
               {"app", 3, 3, "{\"this\":\"info\"}", {:ok, ~c"{}"}}
             ] = Enum.reverse(Test.Nif.get!(:log))
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log_info_lines()

      assert [
               %{severity_text: "INFO", body: %{value: {:string_value, "This is an info"}}} =
                 with_metadata,
               %{severity_text: "INFO", body: %{value: {:string_value, "This is an info"}}} =
                 plaintext,
               %{severity_text: "INFO", body: %{value: {:string_value, "this=info"}}} = logfmt,
               %{severity_text: "INFO", body: %{value: {:string_value, "{\"this\":\"info\"}"}}} =
                 json,
               %{severity_text: "INFO", body: %{value: {:string_value, "{\"this\":\"info\"}"}}} =
                 autodetect
             ] = CollectorMode.logs()

      assert OTLP.attributes(with_metadata) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect",
               "some" => "metadata"
             }

      assert OTLP.attributes(plaintext) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "plaintext"
             }

      assert OTLP.attributes(logfmt) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "logfmt"
             }

      assert OTLP.attributes(json) == %{"appsignal.group" => "app", "appsignal.format" => "json"}

      assert OTLP.attributes(autodetect) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect"
             }
    end
  end

  describe "notice/3 sends the notice log call" do
    defp log_notice_lines do
      metadata = %{some: "metadata"}

      Logger.notice("app", "This is a notice", metadata)
      Logger.notice("app", "This is a notice", :plaintext)
      Logger.notice("app", "this=notice", :logfmt)
      Logger.notice("app", "{\"this\":\"notice\"}", :json)
      Logger.notice("app", "{\"this\":\"notice\"}", :autodetect)
    end

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      log_notice_lines()

      assert [
               {"app", 4, 3, "This is a notice", {:ok, ~c({"some":"metadata"})}},
               {"app", 4, 0, "This is a notice", {:ok, ~c"{}"}},
               {"app", 4, 1, "this=notice", {:ok, ~c"{}"}},
               {"app", 4, 2, "{\"this\":\"notice\"}", {:ok, ~c"{}"}},
               {"app", 4, 3, "{\"this\":\"notice\"}", {:ok, ~c"{}"}}
             ] = Enum.reverse(Test.Nif.get!(:log))
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log_notice_lines()

      assert [
               %{severity_text: "INFO2", body: %{value: {:string_value, "This is a notice"}}} =
                 with_metadata,
               %{severity_text: "INFO2", body: %{value: {:string_value, "This is a notice"}}} =
                 plaintext,
               %{severity_text: "INFO2", body: %{value: {:string_value, "this=notice"}}} = logfmt,
               %{severity_text: "INFO2", body: %{value: {:string_value, "{\"this\":\"notice\"}"}}} =
                 json,
               %{severity_text: "INFO2", body: %{value: {:string_value, "{\"this\":\"notice\"}"}}} =
                 autodetect
             ] = CollectorMode.logs()

      assert OTLP.attributes(with_metadata) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect",
               "some" => "metadata"
             }

      assert OTLP.attributes(plaintext) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "plaintext"
             }

      assert OTLP.attributes(logfmt) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "logfmt"
             }

      assert OTLP.attributes(json) == %{"appsignal.group" => "app", "appsignal.format" => "json"}

      assert OTLP.attributes(autodetect) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect"
             }
    end
  end

  describe "warning/3 sends the warning log call" do
    defp log_warning_lines do
      metadata = %{some: "metadata"}

      Logger.warning("app", "This is a warning", metadata)
      Logger.warning("app", "This is a warning", :plaintext)
      Logger.warning("app", "this=warning", :logfmt)
      Logger.warning("app", "{\"this\":\"warning\"}", :json)
      Logger.warning("app", "{\"this\":\"warning\"}", :autodetect)
    end

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      log_warning_lines()

      assert [
               {"app", 5, 3, "This is a warning", {:ok, ~c({"some":"metadata"})}},
               {"app", 5, 0, "This is a warning", {:ok, ~c"{}"}},
               {"app", 5, 1, "this=warning", {:ok, ~c"{}"}},
               {"app", 5, 2, "{\"this\":\"warning\"}", {:ok, ~c"{}"}},
               {"app", 5, 3, "{\"this\":\"warning\"}", {:ok, ~c"{}"}}
             ] = Enum.reverse(Test.Nif.get!(:log))
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log_warning_lines()

      assert [
               %{severity_text: "WARN", body: %{value: {:string_value, "This is a warning"}}} =
                 with_metadata,
               %{severity_text: "WARN", body: %{value: {:string_value, "This is a warning"}}} =
                 plaintext,
               %{severity_text: "WARN", body: %{value: {:string_value, "this=warning"}}} = logfmt,
               %{severity_text: "WARN", body: %{value: {:string_value, "{\"this\":\"warning\"}"}}} =
                 json,
               %{severity_text: "WARN", body: %{value: {:string_value, "{\"this\":\"warning\"}"}}} =
                 autodetect
             ] = CollectorMode.logs()

      assert OTLP.attributes(with_metadata) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect",
               "some" => "metadata"
             }

      assert OTLP.attributes(plaintext) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "plaintext"
             }

      assert OTLP.attributes(logfmt) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "logfmt"
             }

      assert OTLP.attributes(json) == %{"appsignal.group" => "app", "appsignal.format" => "json"}

      assert OTLP.attributes(autodetect) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect"
             }
    end
  end

  describe "error/3 sends the error log call" do
    defp log_error_lines do
      metadata = %{some: "metadata"}

      Logger.error("app", "This is an error", metadata)
      Logger.error("app", "This is an error", :plaintext)
      Logger.error("app", "this=error", :logfmt)
      Logger.error("app", "{\"this\":\"error\"}", :json)
      Logger.error("app", "{\"this\":\"error\"}", :autodetect)
    end

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      log_error_lines()

      assert [
               {"app", 6, 3, "This is an error", {:ok, ~c({"some":"metadata"})}},
               {"app", 6, 0, "This is an error", {:ok, ~c"{}"}},
               {"app", 6, 1, "this=error", {:ok, ~c"{}"}},
               {"app", 6, 2, "{\"this\":\"error\"}", {:ok, ~c"{}"}},
               {"app", 6, 3, "{\"this\":\"error\"}", {:ok, ~c"{}"}}
             ] = Enum.reverse(Test.Nif.get!(:log))
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log_error_lines()

      assert [
               %{severity_text: "ERROR", body: %{value: {:string_value, "This is an error"}}} =
                 with_metadata,
               %{severity_text: "ERROR", body: %{value: {:string_value, "This is an error"}}} =
                 plaintext,
               %{severity_text: "ERROR", body: %{value: {:string_value, "this=error"}}} = logfmt,
               %{severity_text: "ERROR", body: %{value: {:string_value, "{\"this\":\"error\"}"}}} =
                 json,
               %{severity_text: "ERROR", body: %{value: {:string_value, "{\"this\":\"error\"}"}}} =
                 autodetect
             ] = CollectorMode.logs()

      assert OTLP.attributes(with_metadata) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect",
               "some" => "metadata"
             }

      assert OTLP.attributes(plaintext) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "plaintext"
             }

      assert OTLP.attributes(logfmt) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "logfmt"
             }

      assert OTLP.attributes(json) == %{"appsignal.group" => "app", "appsignal.format" => "json"}

      assert OTLP.attributes(autodetect) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect"
             }
    end
  end

  describe "critical/3 sends the critical log call" do
    defp log_critical_lines do
      metadata = %{some: "metadata"}

      Logger.critical("app", "This is a critical", metadata)
      Logger.critical("app", "This is a critical", :plaintext)
      Logger.critical("app", "this=critical", :logfmt)
      Logger.critical("app", "{\"this\":\"critical\"}", :json)
      Logger.critical("app", "{\"this\":\"critical\"}", :autodetect)
    end

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      log_critical_lines()

      assert [
               {"app", 7, 3, "This is a critical", {:ok, ~c({"some":"metadata"})}},
               {"app", 7, 0, "This is a critical", {:ok, ~c"{}"}},
               {"app", 7, 1, "this=critical", {:ok, ~c"{}"}},
               {"app", 7, 2, "{\"this\":\"critical\"}", {:ok, ~c"{}"}},
               {"app", 7, 3, "{\"this\":\"critical\"}", {:ok, ~c"{}"}}
             ] = Enum.reverse(Test.Nif.get!(:log))
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log_critical_lines()

      assert [
               %{severity_text: "ERROR2", body: %{value: {:string_value, "This is a critical"}}} =
                 with_metadata,
               %{severity_text: "ERROR2", body: %{value: {:string_value, "This is a critical"}}} =
                 plaintext,
               %{severity_text: "ERROR2", body: %{value: {:string_value, "this=critical"}}} =
                 logfmt,
               %{
                 severity_text: "ERROR2",
                 body: %{value: {:string_value, "{\"this\":\"critical\"}"}}
               } = json,
               %{
                 severity_text: "ERROR2",
                 body: %{value: {:string_value, "{\"this\":\"critical\"}"}}
               } = autodetect
             ] = CollectorMode.logs()

      assert OTLP.attributes(with_metadata) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect",
               "some" => "metadata"
             }

      assert OTLP.attributes(plaintext) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "plaintext"
             }

      assert OTLP.attributes(logfmt) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "logfmt"
             }

      assert OTLP.attributes(json) == %{"appsignal.group" => "app", "appsignal.format" => "json"}

      assert OTLP.attributes(autodetect) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect"
             }
    end
  end

  describe "alert/3 sends the alert log call" do
    defp log_alert_lines do
      metadata = %{some: "metadata"}

      Logger.alert("app", "This is an alert", metadata)
      Logger.alert("app", "This is an alert", :plaintext)
      Logger.alert("app", "this=alert", :logfmt)
      Logger.alert("app", "{\"this\":\"alert\"}", :json)
      Logger.alert("app", "{\"this\":\"alert\"}", :autodetect)
    end

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      log_alert_lines()

      assert [
               {"app", 8, 3, "This is an alert", {:ok, ~c({"some":"metadata"})}},
               {"app", 8, 0, "This is an alert", {:ok, ~c"{}"}},
               {"app", 8, 1, "this=alert", {:ok, ~c"{}"}},
               {"app", 8, 2, "{\"this\":\"alert\"}", {:ok, ~c"{}"}},
               {"app", 8, 3, "{\"this\":\"alert\"}", {:ok, ~c"{}"}}
             ] = Enum.reverse(Test.Nif.get!(:log))
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log_alert_lines()

      assert [
               %{severity_text: "ERROR3", body: %{value: {:string_value, "This is an alert"}}} =
                 with_metadata,
               %{severity_text: "ERROR3", body: %{value: {:string_value, "This is an alert"}}} =
                 plaintext,
               %{severity_text: "ERROR3", body: %{value: {:string_value, "this=alert"}}} = logfmt,
               %{severity_text: "ERROR3", body: %{value: {:string_value, "{\"this\":\"alert\"}"}}} =
                 json,
               %{severity_text: "ERROR3", body: %{value: {:string_value, "{\"this\":\"alert\"}"}}} =
                 autodetect
             ] = CollectorMode.logs()

      assert OTLP.attributes(with_metadata) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect",
               "some" => "metadata"
             }

      assert OTLP.attributes(plaintext) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "plaintext"
             }

      assert OTLP.attributes(logfmt) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "logfmt"
             }

      assert OTLP.attributes(json) == %{"appsignal.group" => "app", "appsignal.format" => "json"}

      assert OTLP.attributes(autodetect) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect"
             }
    end
  end

  describe "emergency/3 sends the emergency log call" do
    defp log_emergency_lines do
      metadata = %{some: "metadata"}

      Logger.emergency("app", "This is an emergency", metadata)
      Logger.emergency("app", "This is an emergency", :plaintext)
      Logger.emergency("app", "this=emergency", :logfmt)
      Logger.emergency("app", "{\"this\":\"emergency\"}", :json)
      Logger.emergency("app", "{\"this\":\"emergency\"}", :autodetect)
    end

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      log_emergency_lines()

      assert [
               {"app", 9, 3, "This is an emergency", {:ok, ~c({"some":"metadata"})}},
               {"app", 9, 0, "This is an emergency", {:ok, ~c"{}"}},
               {"app", 9, 1, "this=emergency", {:ok, ~c"{}"}},
               {"app", 9, 2, "{\"this\":\"emergency\"}", {:ok, ~c"{}"}},
               {"app", 9, 3, "{\"this\":\"emergency\"}", {:ok, ~c"{}"}}
             ] = Enum.reverse(Test.Nif.get!(:log))
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      log_emergency_lines()

      assert [
               %{severity_text: "FATAL", body: %{value: {:string_value, "This is an emergency"}}} =
                 with_metadata,
               %{severity_text: "FATAL", body: %{value: {:string_value, "This is an emergency"}}} =
                 plaintext,
               %{severity_text: "FATAL", body: %{value: {:string_value, "this=emergency"}}} =
                 logfmt,
               %{
                 severity_text: "FATAL",
                 body: %{value: {:string_value, "{\"this\":\"emergency\"}"}}
               } = json,
               %{
                 severity_text: "FATAL",
                 body: %{value: {:string_value, "{\"this\":\"emergency\"}"}}
               } = autodetect
             ] = CollectorMode.logs()

      assert OTLP.attributes(with_metadata) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect",
               "some" => "metadata"
             }

      assert OTLP.attributes(plaintext) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "plaintext"
             }

      assert OTLP.attributes(logfmt) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "logfmt"
             }

      assert OTLP.attributes(json) == %{"appsignal.group" => "app", "appsignal.format" => "json"}

      assert OTLP.attributes(autodetect) == %{
               "appsignal.group" => "app",
               "appsignal.format" => "autodetect"
             }
    end
  end
end
