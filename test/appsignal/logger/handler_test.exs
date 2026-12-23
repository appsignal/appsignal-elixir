defmodule Appsignal.Logger.HandlerTest do
  use ExUnit.Case
  use AppsignalTest.Modes
  require Logger
  alias AppsignalTest.OTLP

  setup do
    start_supervised!(Appsignal.Test.Nif)
    on_exit(fn -> Appsignal.Logger.Handler.remove() end)
    :ok
  end

  case Version.compare(System.version(), "1.15.0") do
    :lt ->
      nil

    _ ->
      describe "add/2 sets up a :logger handler" do
        @tag :skip_env_test_no_nif
        test "in agent mode" do
          AgentMode.start()
          Appsignal.Logger.Handler.add("some_group")

          Logger.error("A bad thing happened!")

          assert [
                   {"some_group", 6, 3, "A bad thing happened!", {:ok, json}}
                 ] = Appsignal.Test.Nif.get!(:log)

          assert %{"domain" => ["elixir"]} = Jason.decode!(json)
        end

        @tag mode: :collector
        test "in collector mode" do
          CollectorMode.start()
          Appsignal.Logger.Handler.add("some_group")

          Logger.error("A bad thing happened!")

          assert [
                   %{
                     severity_text: "ERROR",
                     body: %{value: {:string_value, "A bad thing happened!"}}
                   } = record
                 ] = CollectorMode.logs()

          assert %{
                   "appsignal.group" => "some_group",
                   "appsignal.format" => "autodetect",
                   "domain" => "[:elixir]"
                 } = OTLP.attributes(record)
        end
      end

      describe "replaces invalid UTF-8 and stays attached" do
        @tag :skip_env_test_no_nif
        test "in agent mode" do
          AgentMode.start()
          Appsignal.Logger.Handler.add("some_group")

          Logger.error("user_agent=" <> <<0xFF, 0xFE>>)
          Logger.error("A bad thing happened!")

          assert {:ok, _} = :logger.get_handler_config(:appsignal_log)

          messages =
            for {"some_group", 6, 3, message, _} <- Appsignal.Test.Nif.get!(:log), do: message

          assert Enum.sort(messages) ==
                   ["A bad thing happened!", "user_agent=" <> <<0xFFFD::utf8>>]
        end

        @tag mode: :collector
        test "in collector mode" do
          CollectorMode.start()
          Appsignal.Logger.Handler.add("some_group")

          Logger.error("user_agent=" <> <<0xFF, 0xFE>>)
          Logger.error("A bad thing happened!")

          assert {:ok, _} = :logger.get_handler_config(:appsignal_log)

          messages =
            for %{body: %{value: {:string_value, message}}} <- CollectorMode.logs(),
                do: message

          assert Enum.sort(messages) ==
                   ["A bad thing happened!", "user_agent=" <> <<0xFFFD::utf8>>]
        end
      end

      describe "remove/0 removes the :logger handler" do
        test "in agent mode" do
          AgentMode.start()
          Appsignal.Logger.Handler.add("some_group")
          :logger.remove_handler(:appsignal_log)

          Logger.error("A bad thing happened!")

          assert :error = Appsignal.Test.Nif.get(:log)
        end

        @tag mode: :collector
        test "in collector mode" do
          CollectorMode.start()
          Appsignal.Logger.Handler.add("some_group")
          :logger.remove_handler(:appsignal_log)

          Logger.error("A bad thing happened!")

          assert CollectorMode.logs() == []
        end
      end
  end
end
