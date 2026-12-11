if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule Appsignal.OpenTelemetry.CollectorTest do
    use ExUnit.Case

    import AppsignalTest.Utils,
      only: [capture_integration_log: 1, setup_with_env: 1, until: 1, until: 2]

    alias Appsignal.OpenTelemetry
    alias AppsignalTest.{CollectorMode, HTTPServer}
    import AppsignalTest.Collector
    import AppsignalTest.OTLP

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

      # The probes set gauges, which would reach the collector too.
      :ok = :sys.suspend(Appsignal.Probes)
      on_exit(fn -> :sys.resume(Appsignal.Probes) end)

      on_exit(fn -> OpenTelemetry.restart(%{}) end)
    end

    defp start(config, exporters \\ []) do
      capture_integration_log(fn ->
        send(self(), {:mode, OpenTelemetry.restart(config, exporters)})
      end)

      assert_received {:mode, :collector}
    end

    defp stop_sdk, do: :agent = OpenTelemetry.restart(%{})

    defp sdk_children do
      children = Supervisor.which_children(Appsignal.Supervisor)

      for id <- [OpenTelemetry.SDK, OpenTelemetry.Keeper] do
        {^id, child, _type, _modules} = List.keyfind(children, id, 0)
        child
      end
    end

    defp export_span(name) do
      tracer = :opentelemetry.get_tracer(:appsignal_test)
      span_ctx = :otel_tracer.start_span(tracer, name, %{})
      :otel_span.end_span(span_ctx)
    end

    defp add_to_counter(name, value) do
      scope = :opentelemetry.instrumentation_scope("appsignal_test", "0.0.0", :undefined)
      meter = :otel_meter_provider.get_meter(scope)
      :otel_meter.create_counter(meter, name, %{})
      :otel_counter.add(:otel_ctx.get_current(), meter, name, value, %{"tag" => "value"})
    end

    defp lose_provider(supervisor, provider) do
      pid = Process.whereis(supervisor)

      until(
        fn ->
          if Process.whereis(supervisor) == pid do
            if running = Process.whereis(provider), do: Process.exit(running, :kill)
            flunk("OpenTelemetry has not given up on #{provider}")
          end
        end,
        5_000
      )
    end

    test "sends the spans it holds to the collector when shut down" do
      start(%{collector_endpoint: HTTPServer.url(""), push_api_key: "key"})

      export_span("exported span")
      assert span_exports() == []

      stop_sdk()

      assert [%{name: "exported span"}] = spans(span_exports())
    end

    test "sends its configuration as the resource" do
      start(%{
        collector_endpoint: HTTPServer.url(""),
        name: "AppSignal test suite app",
        env: :test,
        push_api_key: "00000000-0000-0000-0000-000000000000",
        revision: "03bd9e",
        otp_app: :appsignal_test_app,
        otp_apps: [:appsignal_test_app, :appsignal_test_app_web],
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

      resource = resource(span_exports())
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
               "appsignal.config.otp_apps" =>
                 {:array_value,
                  [
                    {:string_value, "appsignal_test_app"},
                    {:string_value, "appsignal_test_app_web"}
                  ]},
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

      resource = resource(span_exports())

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

    test "sends header names in lowercase and with dashes" do
      start(%{
        collector_endpoint: HTTPServer.url(""),
        push_api_key: "key",
        request_headers: ["Accept-Language", "content_length"],
        response_headers: ["Content-Type", "cache_control"]
      })

      export_span("exported span")
      stop_sdk()

      resource = resource(span_exports())

      assert resource["appsignal.config.request_headers"] ==
               {:array_value,
                [{:string_value, "accept-language"}, {:string_value, "content-length"}]}

      assert resource["appsignal.config.response_headers"] ==
               {:array_value, [{:string_value, "content-type"}, {:string_value, "cache-control"}]}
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

      resource = resource(span_exports())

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

    test "sends the metrics it holds to the collector when shut down" do
      start(%{
        collector_endpoint: HTTPServer.url(""),
        name: "AppSignal test suite app",
        push_api_key: "00000000-0000-0000-0000-000000000000",
        hostname: "app-1"
      })

      add_to_counter(:counter, 2)
      export_span("exported span")
      assert metric_exports() == []

      stop_sdk()

      metric_exports = metric_exports()
      assert [{"counter", counter}] = metrics(metric_exports)
      assert points(counter) == [{2, %{"tag" => "value"}}]

      assert %{
               "appsignal.config.name" => {:string_value, "AppSignal test suite app"},
               "appsignal.config.push_api_key" =>
                 {:string_value, "00000000-0000-0000-0000-000000000000"},
               "host.name" => {:string_value, "app-1"}
             } = resource(metric_exports)

      assert resource(metric_exports) == resource(span_exports())
    end

    test "sends the log lines to /v1/logs at the collector endpoint" do
      start(%{
        collector_endpoint: HTTPServer.url("/"),
        name: "AppSignal test suite app",
        push_api_key: "00000000-0000-0000-0000-000000000000",
        hostname: "app-1",
        ignore_logs: ["^start$", "Completed .* in .*ms"]
      })

      Appsignal.Logs.OpenTelemetry.log(:warning, "app", "line", %{tag: "value"}, :logfmt)
      export_span("exported span")
      stop_sdk()

      assert [
               %{
                 resource_logs: [
                   %{
                     scope_logs: [
                       %{
                         scope: %{name: "appsignal-logger", version: version},
                         log_records: [
                           %{
                             severity_number: :SEVERITY_NUMBER_WARN,
                             severity_text: "WARN",
                             body: %{value: {:string_value, "line"}}
                           } = record
                         ]
                       }
                     ]
                   }
                 ]
               }
             ] = log_exports = log_exports()

      assert version == to_string(Application.spec(:appsignal, :vsn))

      assert attributes(record) == %{
               "tag" => "value",
               "appsignal.group" => "app",
               "appsignal.format" => "logfmt"
             }

      assert %{
               "appsignal.config.name" => {:string_value, "AppSignal test suite app"},
               "appsignal.config.push_api_key" =>
                 {:string_value, "00000000-0000-0000-0000-000000000000"},
               "appsignal.config.ignore_logs" =>
                 {:array_value,
                  [{:string_value, "^start$"}, {:string_value, "Completed .* in .*ms"}]},
               "host.name" => {:string_value, "app-1"}
             } = resource(log_exports)

      assert resource(log_exports) == resource(span_exports())
    end

    test "warns when the log lines cannot be sent" do
      start(%{collector_endpoint: HTTPServer.refused_url(""), push_api_key: "key"})

      log =
        capture_integration_log(fn ->
          Appsignal.Logs.OpenTelemetry.log(:info, "app", "line", %{}, :autodetect)
          Appsignal.Logs.OpenTelemetry.flush()
        end)

      assert log =~ "[WARNING] AppSignal failed to send 1 log lines to the collector: "
      assert is_pid(Process.whereis(Appsignal.Logs.OpenTelemetry))
    end

    test "sends the spans, metrics and logs to the exporters it is given instead" do
      start(%{collector_endpoint: HTTPServer.url("")},
        spans: {:otel_exporter_pid, self()},
        metrics: {:otel_metric_exporter_pid, {:otel_metric, self()}},
        logs: {CollectorMode.LogExporter, self()}
      )

      export_span("exported span")
      add_to_counter(:counter, 1)
      Appsignal.Logs.OpenTelemetry.log(:info, "app", "line", %{}, :autodetect)
      stop_sdk()

      assert_received {:span, _span}
      assert_received {:otel_metric, _metric}
      assert_received {:otel_log_records, [_record]}
      assert HTTPServer.requests() == []
    end

    test "records metrics through a meter fetched after the meter provider stops" do
      CollectorMode.start()
      metrics_sdk = Process.whereis(:opentelemetry_experimental_sup)
      meter_provider = Process.whereis(:otel_meter_provider_global)

      ExUnit.CaptureLog.capture_log(fn ->
        Process.exit(meter_provider, :kill)

        until(fn ->
          assert Process.whereis(:otel_meter_provider_global) not in [nil, meter_provider]
          assert [_reader] = :otel_meter_server.get_readers()
        end)
      end)

      add_to_counter(:counter, 2)

      assert %{"counter" => counter} = CollectorMode.metrics()
      assert points(counter) == [{2, %{"tag" => "value"}}]
      assert Process.whereis(:opentelemetry_experimental_sup) == metrics_sdk
    end

    test "leaves out options that are not set or empty, but sends a revision and header lists" do
      start(%{
        collector_endpoint: HTTPServer.url("/"),
        push_api_key: "key",
        name: "",
        revision: nil,
        otp_app: nil,
        otp_apps: [],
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

      resource = resource(span_exports())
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

    test "sends only the OTP app names it can read from otp_apps" do
      start(%{
        collector_endpoint: HTTPServer.url(""),
        push_api_key: "key",
        otp_apps: [:appsignal_test_app, nil, "", {:appsignal_test_app_web}, :appsignal_test_app]
      })

      export_span("exported span")
      stop_sdk()

      assert resource(span_exports())["appsignal.config.otp_apps"] ==
               {:array_value, [{:string_value, "appsignal_test_app"}]}
    end

    test "sends a single OTP app in otp_apps as a list" do
      start(%{
        collector_endpoint: HTTPServer.url(""),
        push_api_key: "key",
        otp_apps: :appsignal_test_app
      })

      export_span("exported span")
      stop_sdk()

      assert resource(span_exports())["appsignal.config.otp_apps"] ==
               {:array_value, [{:string_value, "appsignal_test_app"}]}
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
             } = resource(span_exports())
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

      resource = resource(span_exports())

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

      resource = resource(span_exports())

      assert resource["appsignal.config.platform"] == {:string_value, "heroku"}
      assert resource["appsignal.config.revision"] == {:string_value, "4b8a3c"}
      assert resource["host.name"] == {:string_value, "web.1"}
    end

    test "detects Dokku before Heroku" do
      setup_with_env(%{"DOKKU_ROOT" => "/home/dokku", "DYNO" => "web.1"})

      start(%{collector_endpoint: HTTPServer.url(""), push_api_key: "key"})
      export_span("exported span")
      stop_sdk()

      assert resource(span_exports())["appsignal.config.platform"] == {:string_value, "dokku"}
    end

    test "detects the revision from each platform's environment variable" do
      setup_with_env(%{"KAMAL_VERSION" => "kamal-7", "CONTAINER_VERSION" => "scalingo-3"})

      start(%{collector_endpoint: HTTPServer.url(""), push_api_key: "key"})
      export_span("exported span")
      stop_sdk()

      resource = resource(span_exports())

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

      resource = resource(span_exports())

      assert resource["appsignal.config.revision"] == {:string_value, "03bd9e"}
      assert resource["host.name"] == {:string_value, "app-1"}
      assert resource["appsignal.config.platform"] == {:string_value, "heroku"}
    end

    test "sends the spans, metrics and logs through the proxy in http_proxy" do
      start(%{
        collector_endpoint: "http://collector.invalid:8099",
        http_proxy: HTTPServer.url(""),
        push_api_key: "key"
      })

      export_span("proxied span")
      add_to_counter(:proxied_counter, 1)
      Appsignal.Logs.OpenTelemetry.log(:info, "app", "proxied line", %{}, :autodetect)
      stop_sdk()

      until(fn -> assert [%{name: "proxied span"}] = spans(span_exports()) end)
      assert [{"proxied_counter", _data}] = metrics(metric_exports())
      assert [%{body: %{value: {:string_value, "proxied line"}}}] = logs(log_exports())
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
      start(%{collector_endpoint: HTTPServer.url("")}, spans: {SlowExporter, self()})
      assert_received :exporter_initialized
    end

    test "runs OpenTelemetry in AppSignal's supervisor, and stops it without a give-up" do
      start(%{collector_endpoint: HTTPServer.url("")})
      assert [sdk, keeper] = sdk_children()
      assert is_pid(sdk) and is_pid(keeper)

      log = capture_integration_log(&stop_sdk/0)

      refute log =~ "OpenTelemetry stopped"
      refute log =~ "AppSignal restarts OpenTelemetry"
      assert sdk_children() == [:undefined, :undefined]
    end

    # The metric reader asks its supervisor for the meter provider before it
    # registers with it. This exporter starts in the reader and suspends that
    # supervisor until the test resumes it, or for half a second.
    defmodule HeldReaderExporter do
      def init(test) do
        [_reader_sup, supervisor | _] = Process.get(:"$ancestors")
        holder = spawn(fn -> hold(supervisor) end)
        await_suspend(supervisor)
        send(test, {:holder, holder})
        :otel_metric_exporter_pid.init(test)
      end

      defp hold(supervisor) do
        :sys.suspend(supervisor)

        receive do
          :resume -> :ok
        after
          500 -> :ok
        end

        :sys.resume(supervisor)
      end

      defp await_suspend(supervisor) do
        {:messages, messages} = Process.info(supervisor, :messages)

        unless Enum.any?(messages, &match?({:system, _from, :suspend}, &1)) do
          await_suspend(supervisor)
        end
      end

      defdelegate export(metrics, resource, state), to: :otel_metric_exporter_pid
      defdelegate shutdown(state), to: :otel_metric_exporter_pid
    end

    test "starts OpenTelemetry once its metric reader has registered" do
      start(%{collector_endpoint: HTTPServer.url("")}, metrics: {HeldReaderExporter, self()})
      add_to_counter(:counter, 2)
      assert_received {:holder, holder}
      send(holder, :resume)

      assert %{"counter" => counter} = CollectorMode.metrics()
      assert points(counter) == [{2, %{"tag" => "value"}}]
    end

    describe "when AppSignal reloads its configuration" do
      setup do
        config = Application.get_env(:appsignal, :config)

        on_exit(fn ->
          Application.put_env(:appsignal, :config, config)
          _ = Application.stop(:appsignal)
          {:ok, _} = Application.ensure_all_started(:appsignal)
        end)

        [config: config]
      end

      defp reload(config) do
        Application.put_env(:appsignal, :config, config)
        :ok = Appsignal.config_change([], [], [])
      end

      test "chooses the mode once and restarts OpenTelemetry in it", %{config: config} do
        assert OpenTelemetry.mode() == :agent
        assert sdk_children() == [:undefined, :undefined]

        collector_config =
          Map.merge(config, %{collector_endpoint: HTTPServer.url(""), log_level: "debug"})

        log =
          capture_integration_log(fn ->
            reload(collector_config)

            until(
              fn ->
                assert OpenTelemetry.mode() == :collector
                assert [sdk, keeper] = sdk_children()
                assert is_pid(sdk) and is_pid(keeper)
              end,
              5_000
            )
          end)

        assert length(String.split(log, "sending its data to the collector at")) == 2

        reload(config)

        until(
          fn ->
            assert OpenTelemetry.mode() == :agent
            assert sdk_children() == [:undefined, :undefined]
          end,
          5_000
        )

        reload(collector_config)

        until(
          fn ->
            assert OpenTelemetry.mode() == :collector
            assert [sdk, keeper] = sdk_children()
            assert is_pid(sdk) and is_pid(keeper)
          end,
          5_000
        )
      end
    end

    describe "when AppSignal stops while the VM keeps running" do
      setup do
        config = Application.get_env(:appsignal, :config)
        start_supervised!(Appsignal.FakeTimer)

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

      test "sends the spans, metrics and logs it holds to the collector", %{config: config} do
        restart_appsignal(config)
        export_span("held span")
        add_to_counter(:held_counter, 1)
        Appsignal.Logs.OpenTelemetry.log(:info, "app", "held line", %{}, :autodetect)

        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert [%{name: "held span"}] = spans(span_exports())
        assert %{"held_counter" => _data} = Map.new(metrics(metric_exports()))
        assert [%{body: %{value: {:string_value, "held line"}}}] = logs(log_exports())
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

        refute log =~ "OpenTelemetry stopped"
        refute log =~ "AppSignal restarts OpenTelemetry"
        refute log =~ "OpenTelemetry did not stop"
        assert OpenTelemetry.mode() == :collector
        assert Process.whereis(:opentelemetry_sup) == nil
        assert Process.whereis(:opentelemetry_experimental_sup) == nil
        assert Process.whereis(Appsignal.Logs.OpenTelemetry) == nil

        :otel_span.end_span(:otel_tracer.start_span(tracer, "span after the stop", %{}))
        Appsignal.Logs.OpenTelemetry.log(:info, "app", "line after the stop", %{}, :autodetect)
        Process.sleep(100)
        assert span_exports() == []
        assert log_exports() == []
      end

      test "starts and stops no other application while it stops", %{config: config} do
        restart_appsignal(config)
        Appsignal.Logs.OpenTelemetry.log(:info, "app", "held line", %{}, :autodetect)
        controller = Process.whereis(:application_controller)
        :erlang.trace(controller, true, [:receive])
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        :erlang.trace(controller, false, [:receive])

        assert application_requests(controller) == [{:stop_application, :appsignal}]
        assert [%{body: %{value: {:string_value, "held line"}}}] = logs(log_exports())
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

      defp keeper do
        Appsignal.Supervisor
        |> Supervisor.which_children()
        |> List.keyfind(OpenTelemetry.Keeper, 0)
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

      # Stops AppSignal's supervisor for OpenTelemetry as it stops when one of
      # its children stops.
      defp give_up do
        :ok = Supervisor.stop(OpenTelemetry.SDK, :shutdown)
      end

      defp count(log, line), do: length(String.split(log, line)) - 1

      @stopped "[appsignal][ERROR] OpenTelemetry stopped: :shutdown. AppSignal drops the data " <>
                 "it sends to the collector until it starts again"
      @started_again "[INFO] OpenTelemetry started again."
      @failed_to_start "[appsignal][ERROR] OpenTelemetry failed to start:"

      test "starts OpenTelemetry again after it crashes", %{config: config} do
        restart_appsignal(config)
        supervisor = Process.whereis(Appsignal.Supervisor)

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              crash_opentelemetry()
              until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end, 5_000)
            end)
          end)

        assert count(log, @stopped <> ".") == 1
        refute log =~ "AppSignal restarts OpenTelemetry"
        assert sdk_supervisor() == :undefined
        assert OpenTelemetry.mode() == :collector
        assert Process.whereis(Appsignal.Supervisor) == supervisor

        log =
          capture_integration_log(fn ->
            Appsignal.FakeTimer.fire(:retry)
            until(fn -> assert Appsignal.FakeTimer.delays(:step_down) == [300_000] end, 5_000)
          end)

        assert is_pid(opentelemetry())
        assert count(log, @started_again) == 1

        export_span("span after a crash")
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert [%{name: "span after a crash"}] = spans(span_exports())
      end

      @logs_stopped "[appsignal][ERROR] AppSignal's log line exporter stopped: :shutdown. " <>
                      "AppSignal drops the log lines it sends to the collector until it " <>
                      "starts again"
      @logs_started_again "[INFO] AppSignal's log line exporter started again."

      test "starts the log line exporter again after it crashes, and sends spans and metrics",
           %{config: config} do
        restart_appsignal(config)
        sdk = opentelemetry()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              Process.exit(Process.whereis(Appsignal.Logs.OpenTelemetry), :kill)
              until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end)
            end)
          end)

        assert count(log, @logs_stopped <> ".") == 1
        refute log =~ "OpenTelemetry stopped"
        assert Process.whereis(Appsignal.Logs.OpenTelemetry.Supervisor) == nil
        assert opentelemetry() == sdk

        export_span("span while the log line exporter is stopped")
        add_to_counter(:counter_while_the_log_line_exporter_is_stopped, 1)

        log =
          capture_integration_log(fn ->
            Appsignal.FakeTimer.fire(:retry)
            until(fn -> assert Appsignal.FakeTimer.delays(:step_down) == [300_000] end, 5_000)
          end)

        assert count(log, @logs_started_again) == 1

        Appsignal.Logs.OpenTelemetry.log(:info, "app", "line after a crash", %{}, :autodetect)
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert [%{name: "span while the log line exporter is stopped"}] = spans(span_exports())

        assert %{"counter_while_the_log_line_exporter_is_stopped" => _counter} =
                 Map.new(metrics(metric_exports()))

        assert [%{body: %{value: {:string_value, "line after a crash"}}}] = logs(log_exports())
      end

      test "sends log lines while OpenTelemetry is stopped", %{config: config} do
        restart_appsignal(config)
        logs = Process.whereis(Appsignal.Logs.OpenTelemetry)

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              crash_opentelemetry()
              until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end, 5_000)
            end)
          end)

        refute log =~ "AppSignal's log line exporter stopped"
        assert sdk_supervisor() == :undefined
        assert Process.whereis(Appsignal.Logs.OpenTelemetry) == logs

        Appsignal.Logs.OpenTelemetry.log(
          :info,
          "app",
          "line without OpenTelemetry",
          %{},
          :autodetect
        )

        Appsignal.Logs.OpenTelemetry.flush()

        log_exports = log_exports()

        assert [%{body: %{value: {:string_value, "line without OpenTelemetry"}}}] =
                 logs(log_exports)

        resource = resource(log_exports)

        assert resource["appsignal.config.language_integration"] ==
                 {:string_value, @language_integration}

        refute Map.has_key?(resource, "telemetry.sdk.name")
      end

      test "starts the log line exporter after it fails to start, with a wait", %{
        config: config
      } do
        {:ok, blocker} = Agent.start(fn -> nil end, name: Appsignal.Logs.OpenTelemetry)
        on_exit(fn -> if Process.alive?(blocker), do: Agent.stop(blocker) end)

        log =
          capture_integration_log(fn ->
            restart_appsignal(config)
            retry_and_fail()
          end)

        assert Appsignal.FakeTimer.delays(:retry) == [0, 1_000]

        assert count(log, "[appsignal][ERROR] AppSignal's log line exporter failed to start:") ==
                 2

        assert is_pid(opentelemetry())

        Agent.stop(blocker)

        log =
          capture_integration_log(fn ->
            Appsignal.FakeTimer.fire(:retry)
            until(fn -> assert Appsignal.FakeTimer.delays(:step_down) == [600_000] end, 5_000)
          end)

        assert count(log, @logs_started_again) == 1

        Appsignal.Logs.OpenTelemetry.log(:info, "app", "line after starting", %{}, :autodetect)
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert [%{body: %{value: {:string_value, "line after starting"}}}] = logs(log_exports())
      end

      # A tracer fetched while OpenTelemetry is stopped stays a no-op tracer, so
      # the tests that crash part of it fetch one while it runs.
      test "starts OpenTelemetry again after its tracer provider stops", %{config: config} do
        restart_appsignal(config)
        tracer = :opentelemetry.get_tracer(:appsignal_test)
        sdk = opentelemetry()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              Process.exit(Process.whereis(:otel_tracer_provider_global), :kill)
              until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end)
              assert sdk_supervisor() == :undefined

              Appsignal.FakeTimer.fire(:retry)
              until(fn -> assert opentelemetry() not in [:undefined, sdk] end, 5_000)
            end)
          end)

        assert log =~
                 "[WARNING] OpenTelemetry's tracer provider stopped: :killed. " <>
                   "AppSignal restarts OpenTelemetry."

        refute log =~ "OpenTelemetry stopped"

        :otel_span.end_span(:otel_tracer.start_span(tracer, "span from an earlier tracer", %{}))
        export_span("span from a new tracer")
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}

        assert span_exports() |> spans() |> Enum.map(& &1.name) |> Enum.sort() == [
                 "span from a new tracer",
                 "span from an earlier tracer"
               ]
      end

      test "starts OpenTelemetry again after its tracer provider crashes too often", %{
        config: config
      } do
        restart_appsignal(config)
        tracer = :opentelemetry.get_tracer(:appsignal_test)
        sdk = opentelemetry()
        providers = Process.whereis(:otel_tracer_provider_sup)
        keeper = keeper()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              :sys.suspend(keeper)

              until(
                fn ->
                  if Process.whereis(:otel_tracer_provider_sup) == providers do
                    if provider = Process.whereis(:otel_tracer_provider_global),
                      do: Process.exit(provider, :kill)

                    flunk("OpenTelemetry has not given up on its tracer provider")
                  end
                end,
                5_000
              )

              :sys.resume(keeper)
              until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end)
              Appsignal.FakeTimer.fire(:retry)
              until(fn -> assert opentelemetry() not in [:undefined, sdk] end, 5_000)
            end)
          end)

        assert log =~
                 "[WARNING] OpenTelemetry's tracer provider stopped: :killed. " <>
                   "AppSignal restarts OpenTelemetry."

        :otel_span.end_span(:otel_tracer.start_span(tracer, "span after the crashes", %{}))
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert [%{name: "span after the crashes"}] = spans(span_exports())
      end

      test "starts OpenTelemetry again after its batch span processor stops", %{
        config: config
      } do
        restart_appsignal(config)
        tracer = :opentelemetry.get_tracer(:appsignal_test)
        sdk = opentelemetry()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              Process.exit(Process.whereis(:otel_batch_processor_global), :kill)
              until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end)
              Appsignal.FakeTimer.fire(:retry)
              until(fn -> assert opentelemetry() not in [:undefined, sdk] end, 5_000)
            end)
          end)

        assert log =~
                 "[WARNING] OpenTelemetry's batch span processor stopped: :killed. " <>
                   "AppSignal restarts OpenTelemetry."

        :otel_span.end_span(:otel_tracer.start_span(tracer, "span after the crash", %{}))
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert [%{name: "span after the crash"}] = spans(span_exports())
      end

      # OpenTelemetry's batch span processor outlives its supervisor while it
      # exports the spans it holds. This one is frozen until OpenTelemetry has
      # started again and waits for it to set up its exporter.
      test "starts OpenTelemetry again after it starts without its batch span processor", %{
        config: config
      } do
        restart_appsignal(config)
        tracer = :opentelemetry.get_tracer(:appsignal_test)
        processor = Process.whereis(:otel_batch_processor_global)
        on_exit(fn -> Process.exit(processor, :kill) end)

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              :erlang.suspend_process(processor)
              Process.exit(Process.whereis(:otel_span_processor_sup_global), :kill)
              until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end)
              Appsignal.FakeTimer.fire(:retry)

              until(
                fn ->
                  {:messages, messages} = Process.info(processor, :messages)
                  assert Enum.any?(messages, &match?({:system, _from, :get_state}, &1))
                end,
                5_000
              )

              :erlang.resume_process(processor)
              until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0, 1_000] end, 5_000)
              Appsignal.FakeTimer.fire(:retry)

              until(
                fn -> assert Appsignal.FakeTimer.delays(:step_down) == [300_000, 600_000] end,
                5_000
              )
            end)
          end)

        assert log =~
                 "[WARNING] OpenTelemetry's span processors stopped: :killed. " <>
                   "AppSignal restarts OpenTelemetry."

        assert log =~
                 "[WARNING] OpenTelemetry's batch span processor stopped: :noproc. " <>
                   "AppSignal restarts OpenTelemetry in 1 second."

        :otel_span.end_span(:otel_tracer.start_span(tracer, "span after the restarts", %{}))
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert [%{name: "span after the restarts"}] = spans(span_exports())
      end

      # Freezes OpenTelemetry's supervisor, which then answers no shutdown
      # request, until the test ends.
      defp freeze_opentelemetry do
        sdk = Process.whereis(:opentelemetry_sup)
        :erlang.suspend_process(sdk)
        on_exit(fn -> Process.exit(sdk, :kill) end)
        sdk
      end

      @killed "[WARNING] OpenTelemetry did not stop within 2 seconds, so AppSignal " <>
                "stopped it without sending the data it still held."

      test "stops when OpenTelemetry does not stop in time", %{config: config} do
        restart_appsignal(config)
        sdk = freeze_opentelemetry()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
            end)
          end)

        assert count(log, @killed) == 1
        refute Process.alive?(sdk)
      end

      test "reloads when OpenTelemetry does not stop in time", %{config: config} do
        restart_appsignal(config)
        freeze_opentelemetry()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              assert within_five_seconds(fn ->
                       :ok = Appsignal.config_change([], [], [])
                       Appsignal.Reloader.await()
                     end) == {:ok, :ok}
            end)
          end)

        assert count(log, @killed) == 1
        refute log =~ "OpenTelemetry stopped"
      end

      # Freezes AppSignal's supervisor for the log line exporter, which then
      # answers no shutdown request, until the test ends.
      defp freeze_logs do
        logs = Process.whereis(Appsignal.Logs.OpenTelemetry.Supervisor)
        :erlang.suspend_process(logs)
        on_exit(fn -> Process.exit(logs, :kill) end)
        logs
      end

      @logs_killed "[WARNING] AppSignal's log line exporter did not stop within 2 seconds, " <>
                     "so AppSignal stopped it without sending the log lines it still held."

      test "stops when the log line exporter does not stop in time", %{config: config} do
        restart_appsignal(config)
        logs = freeze_logs()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
            end)
          end)

        assert count(log, @logs_killed) == 1
        refute log =~ "OpenTelemetry did not stop"
        refute Process.alive?(logs)
      end

      test "restarts OpenTelemetry when the log line exporter does not stop in time", %{
        config: config
      } do
        restart_appsignal(config)
        freeze_logs()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              assert within_five_seconds(fn ->
                       OpenTelemetry.restart(Appsignal.Config.config())
                     end) == {:ok, :collector}
            end)
          end)

        assert count(log, @logs_killed) == 1
        refute log =~ "AppSignal's log line exporter stopped"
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

        refute log =~ "OpenTelemetry stopped"
        refute log =~ "OpenTelemetry did not stop"
        assert OpenTelemetry.mode() == :collector
        assert is_pid(sdk_supervisor()) and is_pid(keeper())
      end

      test "starts OpenTelemetry again after the metrics SDK crashes", %{config: config} do
        restart_appsignal(config)

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              :ok = Supervisor.stop(:opentelemetry_experimental_sup, :crash)
              until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end, 5_000)
            end)
          end)

        assert count(log, @stopped <> ".") == 1
        refute log =~ "AppSignal restarts OpenTelemetry"
        assert sdk_supervisor() == :undefined
        assert Process.whereis(:opentelemetry_sup) == nil
        assert Process.whereis(:opentelemetry_experimental_sup) == nil
        assert Process.whereis(Appsignal.Metrics.OpenTelemetry) == nil

        log =
          capture_integration_log(fn ->
            Appsignal.FakeTimer.fire(:retry)
            until(fn -> assert Appsignal.FakeTimer.delays(:step_down) == [300_000] end, 5_000)
          end)

        assert count(log, @started_again) == 1
        assert is_pid(Process.whereis(:opentelemetry_experimental_sup))
        assert is_pid(Process.whereis(Appsignal.Metrics.OpenTelemetry))
      end

      test "starts OpenTelemetry again after its meter provider crashes too often", %{
        config: config
      } do
        restart_appsignal(config)
        sdk = opentelemetry()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              lose_provider(:otel_meter_provider_sup, :otel_meter_provider_global)
              until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end, 5_000)
              assert sdk_supervisor() == :undefined

              Appsignal.FakeTimer.fire(:retry)
              until(fn -> assert opentelemetry() not in [:undefined, sdk] end, 5_000)
            end)
          end)

        assert log =~
                 "[WARNING] OpenTelemetry's meter provider stopped: :shutdown. " <>
                   "AppSignal restarts OpenTelemetry."

        refute log =~ "OpenTelemetry stopped"

        add_to_counter(:counter_after_the_crashes, 2)
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert %{"counter_after_the_crashes" => counter} = Map.new(metrics(metric_exports()))
        assert points(counter) == [{2, %{"tag" => "value"}}]
      end

      test "logs a stop of OpenTelemetry as a stop, not as a lost meter provider", %{
        config: config
      } do
        restart_appsignal(config)

        log =
          capture_integration_log(fn ->
            give_up()
            until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end)
          end)

        assert count(log, @stopped <> ".") == 1
        refute log =~ "AppSignal restarts OpenTelemetry"
      end

      # Makes OpenTelemetry fail to start until the returned process stops.
      defp block_opentelemetry do
        {:ok, blocker} = Agent.start(fn -> nil end, name: :opentelemetry_sup)
        on_exit(fn -> if Process.alive?(blocker), do: Agent.stop(blocker) end)
        blocker
      end

      test "starts OpenTelemetry after it fails to start", %{config: config} do
        blocker = block_opentelemetry()

        log = capture_integration_log(fn -> restart_appsignal(config) end)

        assert count(log, @failed_to_start <> " {:already_started,") == 1
        assert OpenTelemetry.mode() == :collector
        assert List.keymember?(Application.started_applications(), :appsignal, 0)
        assert Process.whereis(:otel_resource_detector) == nil
        assert Appsignal.FakeTimer.delays(:retry) == [0]

        Agent.stop(blocker)

        log =
          capture_integration_log(fn ->
            Appsignal.FakeTimer.fire(:retry)
            until(fn -> assert Appsignal.FakeTimer.delays(:step_down) == [300_000] end, 5_000)
          end)

        assert is_pid(opentelemetry())
        assert count(log, @started_again) == 1

        export_span("span after starting")
        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert [%{name: "span after starting"}] = spans(span_exports())
      end

      # Fires the newest retry, and waits for the next one, which it sets when
      # OpenTelemetry fails to start again.
      defp retry_and_fail do
        retries = length(Appsignal.FakeTimer.delays(:retry))
        Appsignal.FakeTimer.fire(:retry)
        until(fn -> assert length(Appsignal.FakeTimer.delays(:retry)) == retries + 1 end, 5_000)
      end

      test "retries at once, then waits twice as long after each failure, up to five minutes",
           %{config: config} do
        blocker = block_opentelemetry()

        log =
          capture_integration_log(fn ->
            restart_appsignal(config)
            Enum.each(1..11, fn _ -> retry_and_fail() end)
          end)

        Agent.stop(blocker)

        assert Appsignal.FakeTimer.delays(:retry) == [
                 0,
                 1_000,
                 2_000,
                 4_000,
                 8_000,
                 16_000,
                 32_000,
                 64_000,
                 128_000,
                 256_000,
                 300_000,
                 300_000
               ]

        assert count(log, @failed_to_start) == 12
      end

      test "halves the wait each time OpenTelemetry has run for 300 times as long", %{
        config: config
      } do
        blocker = block_opentelemetry()

        log =
          capture_integration_log(fn ->
            restart_appsignal(config)
            retry_and_fail()
            Agent.stop(blocker)
            Appsignal.FakeTimer.fire(:retry)
            until(fn -> assert Appsignal.FakeTimer.delays(:step_down) == [600_000] end, 5_000)

            Appsignal.FakeTimer.fire(:step_down)
            until(fn -> assert length(Appsignal.FakeTimer.delays(:step_down)) == 2 end)
            Appsignal.FakeTimer.fire(:step_down)
            give_up()
            until(fn -> assert length(Appsignal.FakeTimer.delays(:retry)) == 3 end)
          end)

        assert Appsignal.FakeTimer.delays(:step_down) == [600_000, 300_000]
        assert Appsignal.FakeTimer.delays(:retry) == [0, 1_000, 0]
        assert count(log, @stopped <> ".") == 1
      end

      test "keeps the wait when OpenTelemetry stops before it has run for 300 times as long",
           %{config: config} do
        blocker = block_opentelemetry()

        log =
          capture_integration_log(fn ->
            restart_appsignal(config)
            retry_and_fail()
            Agent.stop(blocker)
            Appsignal.FakeTimer.fire(:retry)
            until(fn -> assert Appsignal.FakeTimer.delays(:step_down) == [600_000] end, 5_000)

            give_up()
            until(fn -> assert length(Appsignal.FakeTimer.delays(:retry)) == 3 end)
            Appsignal.FakeTimer.fire(:step_down)
            Appsignal.FakeTimer.fire(:retry)
            until(fn -> assert length(Appsignal.FakeTimer.delays(:step_down)) == 2 end, 5_000)

            give_up()
            until(fn -> assert length(Appsignal.FakeTimer.delays(:retry)) == 4 end)
          end)

        assert Appsignal.FakeTimer.delays(:step_down) == [600_000, 1_200_000]
        assert Appsignal.FakeTimer.delays(:retry) == [0, 1_000, 2_000, 4_000]
        assert count(log, @stopped <> " in 2 seconds.") == 1
        assert count(log, @stopped <> " in 4 seconds.") == 1
      end

      test "retries at once again after a reload", %{config: config} do
        blocker = block_opentelemetry()

        capture_integration_log(fn ->
          restart_appsignal(config)
          retry_and_fail()
          retry_and_fail()
          :ok = Appsignal.config_change([], [], [])
          :ok = Appsignal.Reloader.await()
        end)

        Agent.stop(blocker)

        assert Appsignal.FakeTimer.delays(:retry) == [0, 1_000, 2_000, 0]
      end

      defmodule Pause do
        use GenServer

        def start_link(test), do: GenServer.start_link(__MODULE__, test)

        @impl true
        def init(test) do
          Process.flag(:trap_exit, true)
          {:ok, test}
        end

        @impl true
        def terminate(_reason, test) do
          send(test, {:stopping, self()})

          receive do
            :continue -> :ok
          end
        end
      end

      test "starts nothing when a retry is due while AppSignal stops", %{config: config} do
        restart_appsignal(config)
        supervisor = Process.whereis(Appsignal.Supervisor)

        {:ok, _pause} =
          Supervisor.start_child(supervisor, %{
            id: Pause,
            start: {Pause, :start_link, [self()]},
            restart: :temporary,
            shutdown: :infinity
          })

        log =
          capture_integration_log(fn ->
            give_up()
            until(fn -> assert Appsignal.FakeTimer.delays(:retry) == [0] end)

            controller = Process.whereis(:application_controller)
            :erlang.trace(controller, true, [:receive])
            stop = Task.async(fn -> Application.stop(:appsignal) end)
            assert_receive {:stopping, pause}, 5_000

            Appsignal.FakeTimer.fire(:retry)

            until(fn ->
              {:messages, messages} = Process.info(supervisor, :messages)
              assert Enum.any?(messages, &match?({:"$gen_call", _, {:restart_child, _}}, &1))
            end)

            send(pause, :continue)
            assert Task.await(stop, 5_000) == :ok
            :erlang.trace(controller, false, [:receive])

            assert application_requests(controller) == [{:stop_application, :appsignal}]
          end)

        refute log =~ @started_again
        assert Process.whereis(:opentelemetry_sup) == nil
      end

      # The meter provider fails to start when its instruments table exists,
      # after the metrics SDK has started its supervisor.
      test "starts OpenTelemetry after the metrics SDK fails to start", %{config: config} do
        table = :ets.new(:instruments_otel_meter_provider_global, [:named_table, :public])

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn -> restart_appsignal(config) end)
          end)

        assert count(log, "[appsignal][ERROR] OpenTelemetry metrics failed to start:") == 1
        assert Process.whereis(:opentelemetry_sup) == nil
        assert Process.whereis(:opentelemetry_experimental_sup) == nil
        assert List.keymember?(Application.started_applications(), :appsignal, 0)
        assert Appsignal.FakeTimer.delays(:retry) == [0]

        :ets.delete(table)

        log =
          capture_integration_log(fn ->
            Appsignal.FakeTimer.fire(:retry)
            until(fn -> assert Appsignal.FakeTimer.delays(:step_down) == [300_000] end, 5_000)
          end)

        assert count(log, @started_again) == 1
        assert is_pid(Process.whereis(:opentelemetry_experimental_sup))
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

        until(fn -> assert [%{name: "restarted span"}] = spans(span_exports()) end)
      end
    end
  end
end
