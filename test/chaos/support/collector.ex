defmodule AppsignalTest.Chaos.Collector do
  @moduledoc """
  A fake AppSignal collector for one chaos case, on a free local port, that
  keeps only what the case asks of it: the highest `n` among the `load <n>`
  spans it received, and how many trace and metric exports reached it.

  `set/2` breaks it: `:down` refuses connections, `{:status, code}` answers
  every export with that status, `{:slow, ms}` answers each export that late,
  and `:ok` mends it.
  """

  defmodule Router do
    @moduledoc false
    @behaviour Plug

    import Plug.Conn

    @impl true
    def init(table), do: table

    @impl true
    def call(conn, table) do
      case mode(table) do
        {:status, code} ->
          count(table, :refused)
          send_resp(conn, code, "")

        {:slow, ms} ->
          wait(table, ms)
          receive_export(conn, table)

        _ ->
          receive_export(conn, table)
      end
    end

    defp receive_export(conn, table) do
      {:ok, body, conn} = read_all(conn, "")

      case conn.request_path do
        "/v1/traces" ->
          count(table, :trace_exports)
          record_spans(table, body)

        "/v1/metrics" ->
          count(table, :metric_exports)

        _ ->
          count(table, :other_requests)
      end

      send_resp(conn, 200, "")
    end

    defp read_all(conn, acc) do
      case read_body(conn) do
        {:ok, body, conn} -> {:ok, acc <> body, conn}
        {:more, body, conn} -> read_all(conn, acc <> body)
      end
    end

    defp record_spans(table, body) do
      request =
        :opentelemetry_exporter_trace_service_pb.decode_msg(body, :export_trace_service_request)

      for %{scope_spans: scope_spans} <- request.resource_spans,
          %{spans: spans} <- scope_spans,
          %{name: "load " <> seq} <- spans do
        seq = String.to_integer(seq)
        :ets.update_counter(table, :spans, 1, {:spans, 0})
        :ets.select_replace(table, [{{:max_seq, :"$1"}, [{:<, :"$1", seq}], [{{:max_seq, seq}}]}])
      end
    end

    defp wait(table, ms) do
      deadline = System.monotonic_time(:millisecond) + ms
      wait_until(table, deadline)
    end

    defp wait_until(table, deadline) do
      if match?({:slow, _}, mode(table)) and System.monotonic_time(:millisecond) < deadline do
        Process.sleep(50)
        wait_until(table, deadline)
      end
    end

    defp mode(table) do
      [{:mode, mode}] = :ets.lookup(table, :mode)
      mode
    end

    defp count(table, key), do: :ets.update_counter(table, key, 1, {key, 0})
  end

  @doc "Starts a collector, linked to the caller."
  def start do
    table = :ets.new(__MODULE__, [:public, :set])
    :ets.insert(table, [{:mode, :ok}, {:max_seq, 0}])
    ref = make_ref()
    port = free_port()
    {:ok, _pid} = Plug.Cowboy.http(Router, table, ip: {127, 0, 0, 1}, port: port, ref: ref)
    %{table: table, ref: ref, port: port}
  end

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(socket)
    :ok = :gen_tcp.close(socket)
    port
  end

  @doc "A `scheme` URL on a local port that refuses connections."
  def refused_url(scheme), do: "#{scheme}://127.0.0.1:#{free_port()}"

  def stop(collector), do: Plug.Cowboy.shutdown(collector.ref)

  def url(collector), do: "http://127.0.0.1:#{collector.port}"

  @doc "The highest `n` among the `load <n>` spans received."
  def max_seq(collector), do: get(collector, :max_seq)

  @doc "How many trace and metric exports it received, and refused."
  def counts(collector) do
    Map.new([:spans, :trace_exports, :metric_exports, :refused], &{&1, get(collector, &1)})
  end

  def set(collector, :down) do
    :ets.insert(collector.table, {:mode, :down})
    :ok = :ranch.suspend_listener(collector.ref)

    for pid <- :ranch.procs(collector.ref, :connections), do: Process.exit(pid, :kill)
    :ok
  end

  def set(collector, mode) do
    previous = get(collector, :mode)
    :ets.insert(collector.table, {:mode, mode})
    if previous == :down, do: :ok = :ranch.resume_listener(collector.ref)
    :ok
  end

  defp get(collector, key) do
    case :ets.lookup(collector.table, key) do
      [{^key, value}] -> value
      [] -> 0
    end
  end
end
