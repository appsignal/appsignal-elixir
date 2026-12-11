if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule Appsignal.OpenTelemetry.CollectorTest do
    use ExUnit.Case

    import AppsignalTest.Utils,
      only: [capture_integration_log: 1, setup_with_env: 1, until: 1, until: 2]

    alias Appsignal.OpenTelemetry
    alias AppsignalTest.HTTPServer
    import AppsignalTest.Collector

    @language_integration "elixir-#{Application.spec(:appsignal, :vsn)}"

    @sdk_attributes [
      "process.executable.name",
      "process.runtime.name",
      "process.runtime.version",
      "process.runtime.description",
      "service.version",
      "telemetry.sdk.name",
      "telemetry.sdk.language",
      "telemetry.sdk.version"
    ]

    setup do
      start_supervised!(Appsignal.Test.Nif)
      start_supervised!(HTTPServer)

      on_exit(fn -> OpenTelemetry.start(%{}) end)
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
      start(%{collector_endpoint: HTTPServer.url(""), push_api_key: "key"})

      export_span("exported span")
      assert exports() == []

      stop_sdk()

      assert spans(exports()) == ["exported span"]
    end

    test "sends its configuration as the resource" do
      start(%{
        collector_endpoint: HTTPServer.url(""),
        name: "AppSignal test suite app",
        env: :test,
        push_api_key: "00000000-0000-0000-0000-000000000000",
        revision: "03bd9e",
        otp_app: :appsignal_test_app,
        service_name: "web",
        hostname: "app-1",
        filter_attributes: ["user.email"],
        filter_parameters: ["password", "secret"],
        filter_session_data: ["token"],
        ignore_actions: ["GET /health"],
        ignore_errors: ["Ecto.NoResultsError"],
        ignore_logs: ["^Healthy$"],
        ignore_namespaces: ["admin"],
        request_headers: ["accept", "content-length"],
        response_headers: ["content-type", "cache-control"],
        send_params: false,
        send_session_data: true
      })

      export_span("exported span")
      stop_sdk()

      resource = resource(exports())
      assert %{"service.instance.id" => {:string_value, instance_id}} = resource

      assert instance_id =~
               ~r/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/

      assert Map.drop(resource, @sdk_attributes) == %{
               "appsignal.config.name" => {:string_value, "AppSignal test suite app"},
               "appsignal.config.environment" => {:string_value, "test"},
               "appsignal.config.push_api_key" =>
                 {:string_value, "00000000-0000-0000-0000-000000000000"},
               "appsignal.config.revision" => {:string_value, "03bd9e"},
               "appsignal.config.app_path" => {:string_value, File.cwd!()},
               "appsignal.config.otp_app" => {:string_value, "appsignal_test_app"},
               "appsignal.config.language_integration" => {:string_value, @language_integration},
               "service.name" => {:string_value, "web"},
               "host.name" => {:string_value, "app-1"},
               "service.instance.id" => {:string_value, instance_id},
               "process.pid" => {:int_value, String.to_integer(System.pid())},
               "appsignal.config.filter_attributes" =>
                 {:array_value, [{:string_value, "user.email"}]},
               "appsignal.config.filter_request_query_parameters" =>
                 {:array_value, [{:string_value, "password"}, {:string_value, "secret"}]},
               "appsignal.config.filter_request_payload" =>
                 {:array_value, [{:string_value, "password"}, {:string_value, "secret"}]},
               "appsignal.config.filter_function_parameters" =>
                 {:array_value, [{:string_value, "password"}, {:string_value, "secret"}]},
               "appsignal.config.filter_request_session_data" =>
                 {:array_value, [{:string_value, "token"}]},
               "appsignal.config.ignore_actions" =>
                 {:array_value, [{:string_value, "GET /health"}]},
               "appsignal.config.ignore_errors" =>
                 {:array_value, [{:string_value, "Ecto.NoResultsError"}]},
               "appsignal.config.ignore_logs" => {:array_value, [{:string_value, "^Healthy$"}]},
               "appsignal.config.ignore_namespaces" => {:array_value, [{:string_value, "admin"}]},
               "appsignal.config.request_headers" =>
                 {:array_value, [{:string_value, "accept"}, {:string_value, "content-length"}]},
               "appsignal.config.response_headers" =>
                 {:array_value,
                  [{:string_value, "content-type"}, {:string_value, "cache-control"}]},
               "appsignal.config.send_request_query_parameters" => {:bool_value, false},
               "appsignal.config.send_request_payload" => {:bool_value, false},
               "appsignal.config.send_function_parameters" => {:bool_value, false},
               "appsignal.config.send_request_session_data" => {:bool_value, true}
             }
    end

    test "sends a filter_parameters list longer than 255 characters whole" do
      filter_parameters = ~w(
        password password_confirmation current_password new_password secret
        token access_token refresh_token api_key private_key credit_card
        card_number cvv expiry_date iban account_number social_security_number
        date_of_birth phone_number email_address billing_address
        passport_number session_id
      )

      assert String.length(Enum.join(filter_parameters, ",")) > 255

      start(%{
        collector_endpoint: HTTPServer.url(""),
        push_api_key: "key",
        filter_parameters: filter_parameters
      })

      export_span("exported span")
      stop_sdk()

      resource = resource(exports())

      assert resource["appsignal.config.filter_request_payload"] ==
               {:array_value,
                [
                  {:string_value, "password"},
                  {:string_value, "password_confirmation"},
                  {:string_value, "current_password"},
                  {:string_value, "new_password"},
                  {:string_value, "secret"},
                  {:string_value, "token"},
                  {:string_value, "access_token"},
                  {:string_value, "refresh_token"},
                  {:string_value, "api_key"},
                  {:string_value, "private_key"},
                  {:string_value, "credit_card"},
                  {:string_value, "card_number"},
                  {:string_value, "cvv"},
                  {:string_value, "expiry_date"},
                  {:string_value, "iban"},
                  {:string_value, "account_number"},
                  {:string_value, "social_security_number"},
                  {:string_value, "date_of_birth"},
                  {:string_value, "phone_number"},
                  {:string_value, "email_address"},
                  {:string_value, "billing_address"},
                  {:string_value, "passport_number"},
                  {:string_value, "session_id"}
                ]}

      assert resource["appsignal.config.filter_request_query_parameters"] ==
               resource["appsignal.config.filter_request_payload"]

      assert resource["appsignal.config.filter_function_parameters"] ==
               resource["appsignal.config.filter_request_payload"]
    end

    test "sends empty lists as empty arrays" do
      start(%{
        collector_endpoint: HTTPServer.url(""),
        push_api_key: "key",
        filter_attributes: [],
        filter_parameters: [],
        filter_session_data: [],
        ignore_actions: [],
        ignore_errors: [],
        ignore_logs: [],
        ignore_namespaces: [],
        request_headers: [],
        response_headers: []
      })

      export_span("exported span")
      stop_sdk()

      resource = resource(exports())

      assert resource["appsignal.config.filter_attributes"] == {:array_value, []}
      assert resource["appsignal.config.filter_request_query_parameters"] == {:array_value, []}
      assert resource["appsignal.config.filter_request_payload"] == {:array_value, []}
      assert resource["appsignal.config.filter_function_parameters"] == {:array_value, []}
      assert resource["appsignal.config.filter_request_session_data"] == {:array_value, []}
      assert resource["appsignal.config.ignore_actions"] == {:array_value, []}
      assert resource["appsignal.config.ignore_errors"] == {:array_value, []}
      assert resource["appsignal.config.ignore_logs"] == {:array_value, []}
      assert resource["appsignal.config.ignore_namespaces"] == {:array_value, []}
      assert resource["appsignal.config.request_headers"] == {:array_value, []}
      assert resource["appsignal.config.response_headers"] == {:array_value, []}
    end

    test "leaves out options that are not set or empty, but sends a revision and header lists" do
      start(%{
        collector_endpoint: HTTPServer.url("/"),
        push_api_key: "key",
        name: "",
        revision: nil,
        service_name: "",
        hostname: nil,
        filter_parameters: nil,
        ignore_errors: "",
        send_params: nil,
        send_session_data: "",
        request_headers: nil,
        response_headers: nil
      })

      export_span("exported span")
      stop_sdk()

      resource = resource(exports())
      {:ok, hostname} = :inet.gethostname()
      assert %{"service.instance.id" => {:string_value, instance_id}} = resource

      assert Map.drop(resource, @sdk_attributes) == %{
               "appsignal.config.push_api_key" => {:string_value, "key"},
               "appsignal.config.revision" => {:string_value, "unknown"},
               "appsignal.config.app_path" => {:string_value, File.cwd!()},
               "appsignal.config.language_integration" => {:string_value, @language_integration},
               "service.name" => {:string_value, "app"},
               "host.name" => {:string_value, List.to_string(hostname)},
               "service.instance.id" => {:string_value, instance_id},
               "process.pid" => {:int_value, String.to_integer(System.pid())},
               "appsignal.config.request_headers" => {:array_value, []},
               "appsignal.config.response_headers" => {:array_value, []}
             }
    end

    test "sends the attributes the SDK detected, with its own in place of the same keys" do
      System.put_env(
        "OTEL_RESOURCE_ATTRIBUTES",
        "deployment.environment=staging,appsignal.config.name=detected"
      )

      System.put_env("OTEL_SERVICE_NAME", "detected")

      on_exit(fn ->
        System.delete_env("OTEL_RESOURCE_ATTRIBUTES")
        System.delete_env("OTEL_SERVICE_NAME")
      end)

      start(%{
        collector_endpoint: HTTPServer.url(""),
        push_api_key: "key",
        name: "AppSignal test suite app",
        service_name: "web"
      })

      export_span("exported span")
      stop_sdk()

      assert %{
               "deployment.environment" => {:string_value, "staging"},
               "telemetry.sdk.name" => {:string_value, "opentelemetry"},
               "telemetry.sdk.language" => {:string_value, "erlang"},
               "telemetry.sdk.version" => {:string_value, "1.7.0"},
               "process.runtime.name" => {:string_value, "BEAM"},
               "appsignal.config.name" => {:string_value, "AppSignal test suite app"},
               "appsignal.config.push_api_key" => {:string_value, "key"},
               "service.name" => {:string_value, "web"}
             } = resource(exports())
    end

    test "replaces invalid UTF-8 in strings and list elements" do
      start(%{
        collector_endpoint: HTTPServer.url(""),
        push_api_key: "key",
        name: <<"caf", 0xE9>>,
        filter_parameters: ["password", <<"secr", 0xFF, "t">>]
      })

      export_span("exported span")
      stop_sdk()

      resource = resource(exports())

      assert resource["appsignal.config.name"] == {:string_value, "caf\uFFFD"}

      assert resource["appsignal.config.filter_request_payload"] ==
               {:array_value, [{:string_value, "password"}, {:string_value, "secr\uFFFDt"}]}
    end

    test "detects the platform, revision and host name on Heroku" do
      setup_with_env(%{
        "DYNO" => "web.1",
        "HEROKU_BUILD_COMMIT" => "",
        "HEROKU_SLUG_COMMIT" => "4b8a3c",
        "RENDER_GIT_COMMIT" => "9d2e1f"
      })

      start(%{collector_endpoint: HTTPServer.url(""), push_api_key: "key"})
      export_span("exported span")
      stop_sdk()

      resource = resource(exports())

      assert resource["appsignal.config.platform"] == {:string_value, "heroku"}
      assert resource["appsignal.config.revision"] == {:string_value, "4b8a3c"}
      assert resource["host.name"] == {:string_value, "web.1"}
    end

    test "detects Dokku before Heroku" do
      setup_with_env(%{"DOKKU_ROOT" => "/home/dokku", "DYNO" => "web.1"})

      start(%{collector_endpoint: HTTPServer.url(""), push_api_key: "key"})
      export_span("exported span")
      stop_sdk()

      assert resource(exports())["appsignal.config.platform"] == {:string_value, "dokku"}
    end

    test "detects the revision from each platform's environment variable" do
      setup_with_env(%{"KAMAL_VERSION" => "kamal-7", "CONTAINER_VERSION" => "scalingo-3"})

      start(%{collector_endpoint: HTTPServer.url(""), push_api_key: "key"})
      export_span("exported span")
      stop_sdk()

      resource = resource(exports())

      assert resource["appsignal.config.revision"] == {:string_value, "kamal-7"}
      refute Map.has_key?(resource, "appsignal.config.platform")
    end

    test "sends the configured revision and host name over the detected ones" do
      setup_with_env(%{"DYNO" => "web.1", "HEROKU_BUILD_COMMIT" => "4b8a3c"})

      start(%{
        collector_endpoint: HTTPServer.url(""),
        push_api_key: "key",
        revision: "03bd9e",
        hostname: "app-1"
      })

      export_span("exported span")
      stop_sdk()

      resource = resource(exports())

      assert resource["appsignal.config.revision"] == {:string_value, "03bd9e"}
      assert resource["host.name"] == {:string_value, "app-1"}
      assert resource["appsignal.config.platform"] == {:string_value, "heroku"}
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

    defmodule SlowExporter do
      def init(test) do
        Process.sleep(100)
        send(test, :exporter_initialized)
        {:ok, test}
      end

      def export(_type, _table, _resource, _test), do: :ok
      def shutdown(_test), do: :ok
    end

    test "starts OpenTelemetry once it has set up its exporter" do
      capture_integration_log(fn ->
        send(self(), {:mode, OpenTelemetry.start(%{collector_endpoint: HTTPServer.url("")})})
      end)

      assert_received {:mode, :collector}

      Application.put_env(:opentelemetry, :processors, [
        {:otel_batch_processor, %{exporter: {SlowExporter, self()}}}
      ])

      start_supervised!(OpenTelemetry.SDK)
      assert_received :exporter_initialized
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
        assert spans(exports()) == ["held span"]
      end

      # A tracer fetched while OpenTelemetry is stopped stays a no-op tracer, so
      # this one is fetched while it runs.
      test "stops OpenTelemetry and sends nothing afterwards", %{config: config} do
        restart_appsignal(config)
        tracer = :opentelemetry.get_tracer(:appsignal_test)

        log =
          capture_integration_log(fn ->
            assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
          end)

        refute log =~ "crashed too often"
        assert OpenTelemetry.mode() == :collector
        assert Process.whereis(:opentelemetry_sup) == nil

        :otel_span.end_span(:otel_tracer.start_span(tracer, "span after the stop", %{}))
        Process.sleep(100)
        assert exports() == []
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

      defp sdk_supervisor do
        Appsignal.Supervisor
        |> Supervisor.which_children()
        |> List.keyfind(OpenTelemetry.SDK, 0)
        |> elem(1)
      end

      # The SDK's tracer provider runs once its start function has returned,
      # which its supervisor answers for only after it has started it. A reload
      # can stop that supervisor while this asks it.
      defp opentelemetry do
        case sdk_supervisor() do
          :undefined ->
            :undefined

          supervisor ->
            supervisor
            |> Supervisor.which_children()
            |> List.keyfind(:opentelemetry, 0)
            |> elem(1)
        end
      catch
        :exit, _reason -> :undefined
      end

      defp watcher do
        Appsignal.Supervisor
        |> Supervisor.which_children()
        |> List.keyfind(OpenTelemetry.SDKWatcher, 0)
        |> elem(1)
      end

      # Makes OpenTelemetry's own supervisor give up, by crashing one of its
      # processes twice.
      defp crash_opentelemetry do
        sdk = Process.whereis(:opentelemetry_sup)
        detector = Process.whereis(:otel_resource_detector)
        Process.exit(detector, :kill)
        until(fn -> assert Process.whereis(:otel_resource_detector) not in [nil, detector] end)
        Process.exit(Process.whereis(:otel_resource_detector), :kill)
        until(fn -> assert Process.whereis(:opentelemetry_sup) != sdk end)
      end

      test "starts OpenTelemetry again after it crashes", %{config: config} do
        restart_appsignal(config)

        sdk = opentelemetry()

        ExUnit.CaptureLog.capture_log(fn ->
          crash_opentelemetry()
          until(fn -> assert opentelemetry() not in [:undefined, sdk] end)
        end)

        export_span("span after a crash")
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert spans(exports()) == ["span after a crash"]
      end

      test "gives up on OpenTelemetry when it keeps crashing", %{config: config} do
        restart_appsignal(config)
        supervisor = Process.whereis(Appsignal.Supervisor)
        sdk_supervisor = sdk_supervisor()

        {_id, watcher, _type, _modules} =
          supervisor
          |> Supervisor.which_children()
          |> List.keyfind(OpenTelemetry.SDKWatcher, 0)

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              ref = Process.monitor(watcher)

              Enum.each(1..4, fn _ ->
                if Process.whereis(:otel_resource_detector), do: crash_opentelemetry()

                until(fn ->
                  refute Process.whereis(:opentelemetry_sup) == nil and
                           Process.alive?(sdk_supervisor)
                end)
              end)

              assert_receive {:DOWN, ^ref, :process, ^watcher, :normal}, 5_000
            end)
          end)

        assert log =~ "[ERROR] OpenTelemetry stopped: :shutdown. It crashed too often"
        give_ups = length(String.split(log, "crashed too often"))
        refute Process.alive?(sdk_supervisor)
        until(fn -> assert sdk_supervisor() == :undefined end)
        assert OpenTelemetry.mode() == :collector
        assert Process.whereis(Appsignal.Supervisor) == supervisor
        assert List.keymember?(Application.started_applications(), :appsignal, 0)

        # The integration log still holds what the storm logged.
        log =
          capture_integration_log(fn ->
            Appsignal.config_change([], [], [])
            until(fn -> assert is_pid(opentelemetry()) end, 5_000)
            reloaded = opentelemetry()
            Appsignal.config_change([], [], [])
            until(fn -> assert opentelemetry() not in [:undefined, reloaded] end, 5_000)
          end)

        assert length(String.split(log, "crashed too often")) == give_ups

        export_span("span after a reload")
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert spans(exports()) == ["span after a reload"]
      end

      test "runs reloads requested back to back one after the other", %{config: config} do
        restart_appsignal(config)
        collector_config = Application.get_env(:appsignal, :config)

        log =
          capture_integration_log(fn ->
            Application.put_env(:appsignal, :config, config)
            :ok = Appsignal.config_change([], [], [])
            Application.put_env(:appsignal, :config, collector_config)
            :ok = Appsignal.config_change([], [], [])
            :ok = Appsignal.Reloader.await()
          end)

        refute log =~ "crashed too often"
        assert OpenTelemetry.mode() == :collector
        assert is_pid(sdk_supervisor()) and is_pid(watcher())
      end

      test "boots with OpenTelemetry stopped when it fails to start", %{config: config} do
        {:ok, blocker} = Agent.start(fn -> nil end, name: :opentelemetry_sup)

        log = capture_integration_log(fn -> restart_appsignal(config) end)
        Agent.stop(blocker)

        assert log =~ "[ERROR] OpenTelemetry failed to start: {:already_started,"
        assert OpenTelemetry.mode() == :collector
        assert List.keymember?(Application.started_applications(), :appsignal, 0)
        assert Process.whereis(:otel_resource_detector) == nil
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
