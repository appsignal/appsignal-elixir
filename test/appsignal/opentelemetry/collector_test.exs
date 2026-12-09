if Appsignal.Dependencies.present?(:appsignal_opentelemetry) and
     Appsignal.Dependencies.present?(:plug_cowboy) do
  defmodule Appsignal.OpenTelemetry.CollectorTest do
    use ExUnit.Case
    import AppsignalTest.Utils, only: [capture_integration_log: 1, until: 1, until: 2]
    alias Appsignal.OpenTelemetry
    alias AppsignalTest.{CollectorMode, HTTPServer}
    import AppsignalTest.Collector
    import AppsignalTest.OTLP

    @language_integration "elixir-#{Application.spec(:appsignal, :vsn)}"

    setup do
      start_supervised!(Appsignal.FakeNif)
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

      for id <- [OpenTelemetry.SDK, OpenTelemetry.SDKWatcher] do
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

    defp exported_span?(tracer, name) do
      :otel_span.end_span(:otel_tracer.start_span(tracer, name, %{}))
      :otel_tracer_provider.force_flush()

      receive do
        {:span, _span} -> true
      after
        1_000 -> false
      end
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
      assert span_exports() == []

      stop_sdk()

      span_exports = span_exports()
      assert [%{name: "exported span"}] = spans(span_exports)

      assert %{
               "appsignal.config.name" => "AppSignal test suite app",
               "appsignal.config.environment" => "test",
               "appsignal.config.push_api_key" => "00000000-0000-0000-0000-000000000000",
               "appsignal.config.revision" => "03bd9e",
               "appsignal.config.app_path" => app_path,
               "appsignal.config.otp_app" => "appsignal_test_app",
               "appsignal.config.language_integration" => @language_integration,
               "service.name" => "web",
               "host.name" => "app-1",
               "service.instance.id" => instance_id,
               "process.pid" => pid
             } = resource(span_exports)

      assert app_path == File.cwd!()

      assert instance_id =~
               ~r/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/

      assert pid == String.to_integer(System.pid())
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
               "appsignal.config.name" => "AppSignal test suite app",
               "appsignal.config.push_api_key" => "00000000-0000-0000-0000-000000000000",
               "host.name" => "app-1"
             } = resource(metric_exports)

      assert resource(metric_exports) == resource(span_exports())
    end

    test "sends the spans and metrics to the exporters it is given instead" do
      start(%{collector_endpoint: HTTPServer.url("")},
        spans: {:otel_exporter_pid, self()},
        metrics: {:otel_metric_exporter_pid, {:otel_metric, self()}}
      )

      export_span("exported span")
      add_to_counter(:counter, 1)
      stop_sdk()

      assert_received {:span, _span}
      assert_received {:otel_metric, _metric}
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

    test "records metrics again after the meter provider crashes too often" do
      CollectorMode.start()
      metrics_sdk = Process.whereis(:opentelemetry_experimental_sup)

      log =
        capture_integration_log(fn ->
          ExUnit.CaptureLog.capture_log(fn ->
            lose_provider(:otel_meter_provider_sup, :otel_meter_provider_global)

            await_restart(
              Process.whereis(OpenTelemetry.SDK),
              :opentelemetry_experimental,
              metrics_sdk
            )
          end)
        end)

      add_to_counter(:counter, 2)
      assert %{"counter" => _counter} = CollectorMode.metrics()

      assert log =~
               "[WARNING] OpenTelemetry's meter provider stopped: :shutdown. " <>
                 "AppSignal restarts OpenTelemetry."
    end

    # A tracer fetched while OpenTelemetry restarts stays a no-op tracer, so
    # this one is fetched before.
    test "sends spans again after the tracer provider crashes too often" do
      CollectorMode.start()
      tracer = :opentelemetry.get_tracer(:appsignal_test)
      sdk = Process.whereis(:opentelemetry_sup)

      ExUnit.CaptureLog.capture_log(fn ->
        lose_provider(:otel_tracer_provider_sup, :otel_tracer_provider_global)
        await_restart(Process.whereis(OpenTelemetry.SDK), :opentelemetry, sdk)
      end)

      assert exported_span?(tracer, "span after the crashes")
    end

    test "sends spans again after the tracer provider crashes once" do
      CollectorMode.start()
      tracer = :opentelemetry.get_tracer(:appsignal_test)
      sdk = Process.whereis(:opentelemetry_sup)

      log =
        capture_integration_log(fn ->
          ExUnit.CaptureLog.capture_log(fn ->
            Process.exit(Process.whereis(:otel_tracer_provider_global), :kill)
            await_restart(Process.whereis(OpenTelemetry.SDK), :opentelemetry, sdk)
          end)
        end)

      assert exported_span?(tracer, "span from a tracer fetched before the crash")
      assert exported_span?(:opentelemetry.get_tracer(), "span from the default tracer")

      assert log =~
               "[WARNING] OpenTelemetry's tracer provider stopped: :killed. " <>
                 "AppSignal restarts OpenTelemetry."
    end

    test "sends spans again after the span processor crashes too often" do
      CollectorMode.start()
      tracer = :opentelemetry.get_tracer(:appsignal_test)
      sdk = Process.whereis(:opentelemetry_sup)
      processors = Process.whereis(:otel_span_processor_sup_global)

      log =
        capture_integration_log(fn ->
          ExUnit.CaptureLog.capture_log(fn ->
            processor = Process.whereis(:otel_batch_processor_global)
            Process.exit(processor, :kill)
            await_restart(processors, :undefined, processor)
            Process.exit(Process.whereis(:otel_batch_processor_global), :kill)
            await_restart(Process.whereis(OpenTelemetry.SDK), :opentelemetry, sdk)
          end)
        end)

      assert exported_span?(tracer, "span after the crashes")

      assert log =~
               "[WARNING] OpenTelemetry's span processors stopped: :shutdown. " <>
                 "AppSignal restarts OpenTelemetry."
    end

    test "runs OpenTelemetry in AppSignal's supervisor, and stops it without a give-up" do
      start(%{collector_endpoint: HTTPServer.url("")})
      assert [sdk, watcher] = sdk_children()
      assert is_pid(sdk) and is_pid(watcher)

      log = capture_integration_log(&stop_sdk/0)

      refute log =~ "crashed too often"
      refute log =~ "AppSignal restarts OpenTelemetry"
      assert sdk_children() == [:undefined, :undefined]
    end

    test "leaves options that are not set out of the resource" do
      start(%{collector_endpoint: HTTPServer.url("/"), push_api_key: "key"})
      export_span("exported span")
      stop_sdk()

      resource = resource(span_exports())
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
      add_to_counter(:proxied_counter, 1)
      stop_sdk()

      until(fn -> assert [%{name: "proxied span"}] = spans(span_exports()) end)
      assert [{"proxied_counter", _data}] = metrics(metric_exports())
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
                assert [sdk, watcher] = sdk_children()
                assert is_pid(sdk) and is_pid(watcher)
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
            assert [sdk, watcher] = sdk_children()
            assert is_pid(sdk) and is_pid(watcher)
          end,
          5_000
        )
      end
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

      test "sends the spans and metrics it holds to the collector", %{config: config} do
        restart_appsignal(config)
        export_span("held span")
        add_to_counter(:held_counter, 1)

        assert within_five_seconds(fn -> Application.stop(:appsignal) end) == {:ok, :ok}
        assert [%{name: "held span"}] = spans(span_exports())
        assert %{"held_counter" => _data} = Map.new(metrics(metric_exports()))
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
        assert Process.whereis(:opentelemetry_experimental_sup) == nil

        :otel_span.end_span(:otel_tracer.start_span(tracer, "span after the stop", %{}))
        Process.sleep(100)
        assert span_exports() == []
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

      # A supervisor answers a call only once it has restarted every child that
      # a crash restarts, so they all run again by the time it reports a new
      # child. It answers nothing once it has given up.
      defp await_restart(supervisor, id, child) do
        until(fn ->
          {^id, restarted, _type, _modules} =
            supervisor |> Supervisor.which_children() |> List.keyfind(id, 0)

          assert restarted not in [:undefined, child]
        end)
      catch
        :exit, _reason -> :ok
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
        ref = Process.monitor(sdk)
        detector = Process.whereis(:otel_resource_detector)
        Process.exit(detector, :kill)
        await_restart(sdk, :otel_resource_detector, detector)
        Process.exit(Process.whereis(:otel_resource_detector), :kill)
        assert_receive {:DOWN, ^ref, :process, ^sdk, _reason}, 5_000
        sdk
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
        assert [%{name: "span after a crash"}] = spans(span_exports())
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
                sdk = crash_opentelemetry()
                await_restart(sdk_supervisor, :opentelemetry, sdk)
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
        assert [%{name: "span after a reload"}] = spans(span_exports())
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

      test "gives up on OpenTelemetry when the metrics SDK keeps crashing", %{config: config} do
        restart_appsignal(config)
        supervisor = Process.whereis(Appsignal.Supervisor)
        sdk_supervisor = sdk_supervisor()
        [_sdk, watcher] = sdk_children()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              ref = Process.monitor(watcher)

              Enum.each(1..4, fn _ ->
                metrics_sdk = Process.whereis(:opentelemetry_experimental_sup)
                Supervisor.stop(metrics_sdk, :crash)
                await_restart(sdk_supervisor, :opentelemetry_experimental, metrics_sdk)
              end)

              assert_receive {:DOWN, ^ref, :process, ^watcher, :normal}, 5_000
            end)
          end)

        assert log =~ "[ERROR] OpenTelemetry stopped: :shutdown. It crashed too often"
        refute Process.alive?(sdk_supervisor)
        until(fn -> assert sdk_supervisor() == :undefined end)
        assert Process.whereis(:opentelemetry_sup) == nil
        assert Process.whereis(:opentelemetry_experimental_sup) == nil
        assert Process.whereis(Appsignal.Metrics.OpenTelemetry) == nil
        assert OpenTelemetry.mode() == :collector
        assert Process.whereis(Appsignal.Supervisor) == supervisor
        assert List.keymember?(Application.started_applications(), :appsignal, 0)
      end

      test "gives up on OpenTelemetry when it keeps losing the meter provider", %{
        config: config
      } do
        restart_appsignal(config)
        sdk_supervisor = sdk_supervisor()
        [_sdk, watcher] = sdk_children()

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn ->
              ref = Process.monitor(watcher)

              Enum.each(1..4, fn _ ->
                metrics_sdk = Process.whereis(:opentelemetry_experimental_sup)
                lose_provider(:otel_meter_provider_sup, :otel_meter_provider_global)
                await_restart(sdk_supervisor, :opentelemetry_experimental, metrics_sdk)
              end)

              assert_receive {:DOWN, ^ref, :process, ^watcher, :normal}, 5_000
            end)
          end)

        assert log =~ "[ERROR] OpenTelemetry stopped: :shutdown. It crashed too often"
        refute Process.alive?(sdk_supervisor)
        assert Process.whereis(:opentelemetry_sup) == nil
        assert Process.whereis(:opentelemetry_experimental_sup) == nil
        assert OpenTelemetry.mode() == :collector
        assert List.keymember?(Application.started_applications(), :appsignal, 0)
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

      # The meter provider fails to start when its instruments table exists,
      # after the metrics SDK has started its supervisor.
      test "boots with the metrics SDK stopped when it fails to start", %{config: config} do
        table = :ets.new(:instruments_otel_meter_provider_global, [:named_table, :public])

        log =
          capture_integration_log(fn ->
            ExUnit.CaptureLog.capture_log(fn -> restart_appsignal(config) end)
          end)

        :ets.delete(table)

        assert log =~ "[ERROR] OpenTelemetry metrics failed to start:"
        assert Process.whereis(:opentelemetry_experimental_sup) == nil
        assert is_pid(Process.whereis(:opentelemetry_sup))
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

        until(fn -> assert [%{name: "restarted span"}] = spans(span_exports()) end)
      end
    end
  end
end
