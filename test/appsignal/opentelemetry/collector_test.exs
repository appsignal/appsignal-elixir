if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule Appsignal.OpenTelemetry.CollectorTest do
    use ExUnit.Case
    import AppsignalTest.Utils, only: [capture_integration_log: 1, until: 1]
    alias Appsignal.OpenTelemetry
    alias AppsignalTest.HTTPServer
    import AppsignalTest.Collector

    setup do
      start_supervised!(Appsignal.FakeNif)
      start_supervised!(HTTPServer)

      on_exit(fn ->
        OpenTelemetry.stop()
        OpenTelemetry.start(%{})
      end)
    end

    defp start(config) do
      capture_integration_log(fn -> send(self(), {:mode, OpenTelemetry.start(config)}) end)
      assert_received {:mode, :collector}
      start_supervised!(OpenTelemetry.SDK)
    end

    defp stop_sdk, do: :ok = stop_supervised(OpenTelemetry.SDK)

    defp export_span(name) do
      tracer = :opentelemetry.get_tracer(:appsignal_test)
      span_ctx = :otel_tracer.start_span(tracer, name, %{})
      :otel_span.end_span(span_ctx)
    end

    test "sends the spans it holds to the collector when shut down" do
      start(%{
        collector_endpoint: HTTPServer.url(""),
        name: "AppSignal test suite app",
        env: :test,
        push_api_key: "00000000-0000-0000-0000-000000000000",
        revision: "03bd9e",
        otp_app: :appsignal_test_app,
        service_name: "web",
        hostname: "app-1"
      })

      export_span("exported span")
      assert exports() == []

      stop_sdk()

      exports = exports()
      assert spans(exports) == ["exported span"]

      assert %{
               "appsignal.config.name" => "AppSignal test suite app",
               "appsignal.config.environment" => "test",
               "appsignal.config.push_api_key" => "00000000-0000-0000-0000-000000000000",
               "appsignal.config.revision" => "03bd9e",
               "appsignal.config.app_path" => app_path,
               "appsignal.config.otp_app" => "appsignal_test_app",
               "appsignal.config.language_integration" => "elixir",
               "service.name" => "web",
               "host.name" => "app-1",
               "service.instance.id" => instance_id,
               "process.pid" => pid
             } = resource(exports)

      assert app_path == File.cwd!()

      assert instance_id =~
               ~r/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/

      assert pid == String.to_integer(System.pid())
    end

    test "leaves options that are not set out of the resource" do
      start(%{collector_endpoint: HTTPServer.url("/"), push_api_key: "key"})
      export_span("exported span")
      stop_sdk()

      resource = resource(exports())
      {:ok, hostname} = :inet.gethostname()

      assert resource["service.name"] == "app"
      assert resource["host.name"] == List.to_string(hostname)

      for key <- ~w(name environment revision otp_app) do
        refute Map.has_key?(resource, "appsignal.config.#{key}")
      end
    end

    test "sends the spans through the proxy in http_proxy" do
      start(%{
        collector_endpoint: "http://collector.invalid:8099",
        http_proxy: HTTPServer.url(""),
        push_api_key: "key"
      })

      export_span("proxied span")
      stop_sdk()

      until(fn -> assert spans(exports()) == ["proxied span"] end)
    end

    describe "when AppSignal stops while the VM keeps running" do
      setup do
        config = Application.get_env(:appsignal, :config)

        on_exit(fn ->
          Application.put_env(:appsignal, :config, config)
          _ = Application.stop(:appsignal)
          {:ok, _} = Application.ensure_all_started(:appsignal)
        end)

        [config: config]
      end

      # Gives up on a call into the application controller that does not return,
      # so that a deadlock fails the test instead of hanging the suite.
      defp within_five_seconds(fun) do
        task = Task.async(fun)
        Task.yield(task, 5_000) || Task.shutdown(task, :brutal_kill)
      end

      defp restart_appsignal(config) do
        Application.put_env(
          :appsignal,
          :config,
          Map.put(config, :collector_endpoint, HTTPServer.url(""))
        )

        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}

        assert {:ok, {:ok, _}} =
                 within_five_seconds(fn -> Application.ensure_all_started(:appsignal) end)

        assert OpenTelemetry.mode() == :collector
      end

      test "sends the spans it holds to the collector", %{config: config} do
        restart_appsignal(config)
        export_span("held span")

        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert OpenTelemetry.mode() == :agent
        assert Process.whereis(:opentelemetry_sup) == nil
        assert spans(exports()) == ["held span"]
      end

      test "starts and stops no other application while it stops", %{config: config} do
        restart_appsignal(config)
        controller = Process.whereis(:application_controller)
        :erlang.trace(controller, true, [:receive])
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        :erlang.trace(controller, false, [:receive])

        assert application_requests(controller) == [{:stop_application, :appsignal}]
      end

      defp application_requests(controller) do
        receive do
          {:trace, ^controller, :receive, {:"$gen_call", _from, request}} ->
            case request do
              {action, app} when action in [:start_application, :stop_application] ->
                [{action, app} | application_requests(controller)]

              {:start_application, app, _type} ->
                [{:start_application, app} | application_requests(controller)]

              _request ->
                application_requests(controller)
            end

          {:trace, ^controller, :receive, _message} ->
            application_requests(controller)
        after
          0 -> []
        end
      end

      test "keeps running with the agent when OpenTelemetry keeps crashing", %{config: config} do
        restart_appsignal(config)
        supervisor = Process.whereis(Appsignal.Supervisor)

        capture_integration_log(fn ->
          ExUnit.CaptureLog.capture_log(fn ->
            for _ <- 1..8 do
              if detector = Process.whereis(:otel_resource_detector) do
                Process.exit(detector, :kill)
              end

              Process.sleep(300)
            end
          end)
        end)

        assert OpenTelemetry.mode() == :agent
        assert Process.whereis(:opentelemetry_sup) == nil
        assert Process.whereis(Appsignal.Supervisor) == supervisor
        assert List.keymember?(Application.started_applications(), :appsignal, 0)
      end

      test "uses the collector again when AppSignal starts again", %{config: config} do
        Application.put_env(
          :appsignal,
          :config,
          Map.put(config, :collector_endpoint, HTTPServer.url(""))
        )

        for _ <- 1..2 do
          assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}

          log =
            capture_integration_log(fn ->
              assert {:ok, {:ok, _}} =
                       within_five_seconds(fn -> Application.ensure_all_started(:appsignal) end)
            end)

          refute log =~ "started before AppSignal"
          assert OpenTelemetry.mode() == :collector
        end

        export_span("restarted span")
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}

        until(fn -> assert spans(exports()) == ["restarted span"] end)
      end
    end
  end
end
