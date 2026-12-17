defmodule Appsignal.TransmitterTest do
  use ExUnit.Case
  alias Appsignal.{Config, Transmitter}
  import AppsignalTest.Utils

  setup do
    Application.put_env(:appsignal, :http_client, FakeFinch)

    on_exit(fn ->
      Application.delete_env(:appsignal, :http_client)
    end)
  end

  describe "transmit/3" do
    test "sends a request with the given configuration as query params" do
      url = "https://example.com"
      payload = %{foo: "bar"}

      config = %{
        push_api_key: "some_push_api_key",
        name: "some_name",
        env: "some_environment",
        hostname: "some_hostname"
      }

      [method, url, headers, body, _options] = Transmitter.transmit(url, {payload, :json}, config)

      assert method == :post

      # The order in which the query parameters are serialized is not
      # stable across Elixir versions.
      assert String.starts_with?(url, "https://example.com")
      assert String.contains?(url, "name=some_name")
      assert String.contains?(url, "hostname=some_hostname")
      assert String.contains?(url, "api_key=some_push_api_key")
      assert String.contains?(url, "environment=some_environment")

      assert headers == [{"Content-Type", "application/json; charset=UTF-8"}]
      assert body == "{\"foo\":\"bar\"}"
    end

    test "uses the stored configuration when no config is given" do
      with_config(
        %{
          push_api_key: "some_push_api_key",
          name: "some_name",
          env: "some_environment",
          hostname: "some_hostname"
        },
        fn ->
          [_method, url, _headers, _body, _options] =
            Transmitter.transmit("https://example.com", {%{foo: "bar"}, :json})

          # The order in which the query parameters are serialized is not
          # stable across Elixir versions.
          assert String.starts_with?(url, "https://example.com")
          assert String.contains?(url, "name=some_name")
          assert String.contains?(url, "hostname=some_hostname")
          assert String.contains?(url, "api_key=some_push_api_key")
          assert String.contains?(url, "environment=some_environment")
        end
      )
    end

    test "uses NDJSON format when specified" do
      payload = [%{foo: "bar"}, %{baz: "quux"}]

      [_method, _url, _headers, body, _options] =
        Transmitter.transmit("https://example.com", {payload, :ndjson})

      assert body == "{\"foo\":\"bar\"}\n{\"baz\":\"quux\"}"
    end

    test "uses an empty body when no payload is given" do
      [_method, _url, _headers, body, _options] = Transmitter.transmit("https://example.com")

      assert body == ""
    end
  end

  describe "request/4" do
    setup do
      Application.delete_env(:appsignal, :http_client)

      on_exit(fn ->
        Supervisor.terminate_child(Appsignal.Supervisor, AppsignalFinch)
        Supervisor.restart_child(Appsignal.Supervisor, AppsignalFinch)
      end)
    end

    test "returns an error when AppSignal's Finch is not running" do
      :ok = Supervisor.terminate_child(Appsignal.Supervisor, AppsignalFinch)

      assert {:error, %ArgumentError{}} = Transmitter.request(:post, "https://example.com")
    end

    test "connects to a plain HTTP logging endpoint" do
      endpoint = "http://127.0.0.1:#{unused_port()}"

      with_config(%{logging_endpoint: endpoint}, fn ->
        :ok = Supervisor.terminate_child(Appsignal.Supervisor, AppsignalFinch)
        {:ok, _} = Supervisor.restart_child(Appsignal.Supervisor, AppsignalFinch)

        assert {:error, %{reason: :econnrefused}} =
                 Transmitter.request(:post, "#{endpoint}/check_ins/json")
      end)
    end
  end

  describe "start_link/0" do
    setup do
      Application.delete_env(:appsignal, :http_client)

      on_exit(fn ->
        Supervisor.terminate_child(Appsignal.Supervisor, AppsignalFinch)
        Supervisor.restart_child(Appsignal.Supervisor, AppsignalFinch)
      end)
    end

    test "starts Finch again after its supervisor is killed" do
      assert {:error, _} = Transmitter.request(:post, "https://127.0.0.1:#{unused_port()}")

      supervisor = Process.whereis(Appsignal.Supervisor)
      finch = Process.whereis(AppsignalFinch.Supervisor)
      Process.exit(finch, :kill)

      until(fn ->
        assert {AppsignalFinch, pid, _, _} =
                 List.keyfind(Supervisor.which_children(Appsignal.Supervisor), AppsignalFinch, 0)

        assert is_pid(pid) and pid != finch
      end)

      assert Process.whereis(Appsignal.Supervisor) == supervisor
    end

    test "logs a warning and leaves Finch stopped when it fails to start" do
      path = "test/fixtures/missing/sslkeylog.txt"

      log =
        with_env(%{"SSLKEYLOGFILE" => path}, fn ->
          capture_integration_log(fn ->
            :ok = Supervisor.terminate_child(Appsignal.Supervisor, AppsignalFinch)

            assert {:ok, :undefined} =
                     Supervisor.restart_child(Appsignal.Supervisor, AppsignalFinch)
          end)
        end)

      assert log =~
               "[WARNING] Failed to start Finch, AppSignal's HTTP client, so check-ins are not " <>
                 "sent until AppSignal restarts: could not open #{inspect(path)}"
    end
  end

  describe "pool_options/0" do
    test "uses the default CA certificate" do
      ssl_options = Transmitter.pool_options() |> get_in([:conn_opts, :transport_opts])

      assert ssl_options[:verify] == :verify_peer
      assert ssl_options[:cacertfile] == Config.ca_file_path()

      assert ssl_options[:versions] == [:"tlsv1.3", :"tlsv1.2"]
      refute Keyword.has_key?(ssl_options, :depth)
      refute Keyword.has_key?(ssl_options, :ciphers)
      refute Keyword.has_key?(ssl_options, :honor_cipher_order)

      assert ssl_options[:customize_hostname_check] == [
               match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
             ]

      refute Keyword.has_key?(ssl_options, :verify_fun)
    end

    test "uses the configured CA certificate" do
      path = "priv/cacert.pem"

      with_config(%{ca_file_path: path}, fn ->
        ssl_options = Transmitter.pool_options() |> get_in([:conn_opts, :transport_opts])

        assert ssl_options[:cacertfile] == path
      end)
    end

    test "logs a warning when the CA certificate file does not exist" do
      path = "test/fixtures/does_not_exist.pem"

      with_config(%{ca_file_path: path}, fn ->
        log = capture_integration_log(fn -> assert Transmitter.pool_options() == [] end)

        assert log =~
                 "[WARNING] Ignoring non-existing or unreadable ca_file_path (#{path}): :enoent"
      end)
    end
  end

  defp unused_port do
    {:ok, socket} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(socket)
    :ok = :gen_tcp.close(socket)
    port
  end
end
