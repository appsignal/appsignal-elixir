defmodule Appsignal.Logger.BackendTest do
  use ExUnit.Case
  use AppsignalTest.Modes
  alias AppsignalTest.OTLP

  setup do
    start_supervised!(Appsignal.Test.Nif)
    :ok
  end

  defp phoenix_event do
    {
      :info,
      self(),
      {
        Logger,
        ~c"foo bar baz",
        {{2023, 2, 23}, {14, 25, 56, 241}},
        [
          erl_level: :info,
          application: :phoenix,
          domain: [:elixir],
          file: "lib/phoenix/logger.ex",
          function: "phoenix_endpoint_start/4",
          gl: self(),
          line: 211,
          mfa: {Phoenix.Logger, :phoenix_endpoint_start, 4},
          module: Phoenix.Logger,
          pid: self(),
          request_id: "F0Z3jGx7KNZWD9gAAAFD",
          time: 1_677_159_356_241_326
        ]
      }
    }
  end

  describe "handle_event/2 sends logs" do
    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      Appsignal.Logger.Backend.handle_event(phoenix_event(), group: "phoenix")

      assert [{"phoenix", 3, 3, "foo bar baz", {:ok, json}}] = Appsignal.Test.Nif.get!(:log)

      assert %{
               "request_id" => "F0Z3jGx7KNZWD9gAAAFD",
               "line" => 211,
               "mfa" => ["Elixir.Phoenix.Logger", "phoenix_endpoint_start", 4]
             } = Jason.decode!(json)
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      Appsignal.Logger.Backend.handle_event(phoenix_event(), group: "phoenix")

      assert [
               %{severity_text: "INFO", body: %{value: {:string_value, "foo bar baz"}}} = record
             ] = CollectorMode.logs()

      assert %{
               "appsignal.group" => "phoenix",
               "appsignal.format" => "autodetect",
               "request_id" => "F0Z3jGx7KNZWD9gAAAFD",
               "line" => 211,
               "mfa" => "{Phoenix.Logger, :phoenix_endpoint_start, 4}"
             } = OTLP.attributes(record)
    end
  end

  describe "handle_event/2 sends logfmt logs" do
    test "in agent mode" do
      AgentMode.start()
      Appsignal.Logger.Backend.handle_event(phoenix_event(), group: "phoenix", format: :logfmt)

      assert [{"phoenix", 3, 1, "foo bar baz", _}] = Appsignal.Test.Nif.get!(:log)
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      Appsignal.Logger.Backend.handle_event(phoenix_event(), group: "phoenix", format: :logfmt)

      assert [
               %{severity_text: "INFO", body: %{value: {:string_value, "foo bar baz"}}} = record
             ] = CollectorMode.logs()

      assert %{"appsignal.group" => "phoenix", "appsignal.format" => "logfmt"} =
               OTLP.attributes(record)
    end
  end

  describe "handle_event/2 replaces invalid UTF-8" do
    test "in agent mode" do
      AgentMode.start()

      Appsignal.Logger.Backend.handle_event(
        {:info, self(), {Logger, ["foo ", <<0xFF>>], {{2023, 2, 23}, {14, 25, 56, 241}}, []}},
        group: "phoenix"
      )

      message = "foo " <> <<0xFFFD::utf8>>
      assert [{"phoenix", 3, 3, ^message, _}] = Appsignal.Test.Nif.get!(:log)
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()

      Appsignal.Logger.Backend.handle_event(
        {:info, self(), {Logger, ["foo ", <<0xFF>>], {{2023, 2, 23}, {14, 25, 56, 241}}, []}},
        group: "phoenix"
      )

      message = "foo " <> <<0xFFFD::utf8>>
      assert [%{body: %{value: {:string_value, ^message}}}] = CollectorMode.logs()
    end
  end
end
