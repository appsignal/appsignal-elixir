defmodule Appsignal.Probes.ErlangProbeTest do
  alias Appsignal.{Probes, Probes.ErlangProbe, Test}
  alias AppsignalTest.OTLP
  import AppsignalTest.Utils
  use ExUnit.Case
  use AppsignalTest.Modes

  test "is added to the probes automatically" do
    until(fn ->
      assert Probes.probes()[:erlang] == (&ErlangProbe.call/1)
    end)
  end

  describe "call/1, the erlang_io gauge" do
    setup :suspend_probes

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      ErlangProbe.call()

      assert [
               {:set_gauge, "erlang_io", input,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"input"})}},
               {:set_gauge, "erlang_io", output,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"output"})}}
             ] = Test.Nif.metrics("erlang_io")

      assert is_float(input)
      assert is_float(output)
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      ErlangProbe.call()

      assert {:gauge, %{data_points: [_, _]}} = gauge = CollectorMode.metrics()["erlang_io"]

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "input"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "output"})
    end
  end

  describe "call/1, the erlang_schedulers gauge" do
    setup :suspend_probes

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      ErlangProbe.call()

      assert [
               {:set_gauge, "erlang_schedulers", total,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"total"})}},
               {:set_gauge, "erlang_schedulers", online,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"online"})}}
             ] = Test.Nif.metrics("erlang_schedulers")

      assert is_float(total)
      assert is_float(online)
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      ErlangProbe.call()

      assert {:gauge, %{data_points: [_, _]}} =
               gauge = CollectorMode.metrics()["erlang_schedulers"]

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "total"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "online"})
    end
  end

  describe "call/1, the erlang_processes gauge" do
    setup :suspend_probes

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      ErlangProbe.call()

      assert [
               {:set_gauge, "erlang_processes", limit,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"limit"})}},
               {:set_gauge, "erlang_processes", count,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"count"})}}
             ] = Test.Nif.metrics("erlang_processes")

      assert is_float(limit)
      assert is_float(count)
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      ErlangProbe.call()

      assert {:gauge, %{data_points: [_, _]}} =
               gauge = CollectorMode.metrics()["erlang_processes"]

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "limit"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "count"})
    end
  end

  describe "call/1, the erlang_memory gauge" do
    setup :suspend_probes

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      ErlangProbe.call()

      assert [
               {:set_gauge, "erlang_memory", total,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"total"})}},
               {:set_gauge, "erlang_memory", processes,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"processes"})}},
               {:set_gauge, "erlang_memory", processes_used,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"processes_used"})}},
               {:set_gauge, "erlang_memory", system,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"system"})}},
               {:set_gauge, "erlang_memory", atom,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"atom"})}},
               {:set_gauge, "erlang_memory", atom_used,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"atom_used"})}},
               {:set_gauge, "erlang_memory", binary,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"binary"})}},
               {:set_gauge, "erlang_memory", code,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"code"})}},
               {:set_gauge, "erlang_memory", ets,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"ets"})}}
             ] = Test.Nif.metrics("erlang_memory")

      assert is_float(total)
      assert is_float(processes)
      assert is_float(processes_used)
      assert is_float(system)
      assert is_float(atom)
      assert is_float(atom_used)
      assert is_float(binary)
      assert is_float(code)
      assert is_float(ets)
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      ErlangProbe.call()

      assert {:gauge, %{data_points: [_, _, _, _, _, _, _, _, _]}} =
               gauge = CollectorMode.metrics()["erlang_memory"]

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "total"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "processes"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{
                 "hostname" => "Bobs-MBP.example.com",
                 "type" => "processes_used"
               })

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "system"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "atom"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "atom_used"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "binary"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "code"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "ets"})
    end
  end

  describe "call/1, the erlang_atoms gauge" do
    setup :suspend_probes

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      ErlangProbe.call()

      assert [
               {:set_gauge, "erlang_atoms", limit,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"limit"})}},
               {:set_gauge, "erlang_atoms", count,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"count"})}}
             ] = Test.Nif.metrics("erlang_atoms")

      assert is_float(limit)
      assert is_float(count)
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      ErlangProbe.call()

      assert {:gauge, %{data_points: [_, _]}} = gauge = CollectorMode.metrics()["erlang_atoms"]

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "limit"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "count"})
    end
  end

  describe "call/1, the total_run_queue_lengths gauge" do
    setup :suspend_probes

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      ErlangProbe.call()

      assert [
               {:set_gauge, "total_run_queue_lengths", total,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"total"})}},
               {:set_gauge, "total_run_queue_lengths", cpu,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"cpu"})}},
               {:set_gauge, "total_run_queue_lengths", io,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","type":"io"})}}
             ] = Test.Nif.metrics("total_run_queue_lengths")

      assert is_float(total)
      assert is_float(cpu)
      assert is_float(io)
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      ErlangProbe.call()

      assert {:gauge, %{data_points: [_, _, _]}} =
               gauge = CollectorMode.metrics()["total_run_queue_lengths"]

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "total"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "cpu"})

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{"hostname" => "Bobs-MBP.example.com", "type" => "io"})
    end
  end

  describe "call/1, the erlang_scheduler_utilization gauge" do
    setup :suspend_probes

    @tag :skip_env_test_no_nif
    test "in agent mode" do
      AgentMode.start()
      sample = ErlangProbe.call()
      ErlangProbe.call(sample)

      assert [
               {:set_gauge, "erlang_scheduler_utilization", utilization,
                {:ok, ~c({"hostname":"Bobs-MBP.example.com","id":"1","type":"normal"})}}
               | _
             ] = Test.Nif.metrics("erlang_scheduler_utilization")

      assert is_float(utilization)
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      sample = ErlangProbe.call()
      ErlangProbe.call(sample)

      assert {:gauge, %{data_points: [_ | _]}} =
               gauge = CollectorMode.metrics()["erlang_scheduler_utilization"]

      assert %{value: {:as_double, _}} =
               OTLP.point(gauge, %{
                 "hostname" => "Bobs-MBP.example.com",
                 "id" => "1",
                 "type" => "normal"
               })
    end
  end

  describe "call/1, without a previous scheduler sample" do
    setup :suspend_probes

    test "in agent mode" do
      AgentMode.start()
      ErlangProbe.call()

      assert Test.Nif.metrics("erlang_scheduler_utilization") == []
    end

    @tag mode: :collector
    test "in collector mode" do
      CollectorMode.start()
      ErlangProbe.call()

      refute Map.has_key?(CollectorMode.metrics(), "erlang_scheduler_utilization")
    end
  end

  defp suspend_probes(_context) do
    :ok = :sys.suspend(Probes)
    on_exit(fn -> :sys.resume(Probes) end)
  end
end
