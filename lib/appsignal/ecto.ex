defmodule Appsignal.Ecto do
  @tracer Application.compile_env(:appsignal, :appsignal_tracer, Appsignal.Tracer)
  @span Application.compile_env(:appsignal, :appsignal_span, Appsignal.Span)
  @appsignal Application.compile_env(:appsignal, :appsignal, Appsignal)
  @attached {__MODULE__, :attached}
  import Appsignal.Utils, only: [module_name: 1, native_to_milliseconds: 1]

  # For each measurement Ecto emits, the tag combinations we want to fan out to.
  # `:hostname` -> tagged by repo + hostname (BEAM-side dimension).
  # `:source` -> tagged by repo + source (table-side dimension), only relevant
  # for measurements that vary with the query shape.
  @measurement_tag_modes [
    query_time: [:hostname, :source],
    queue_time: [:hostname],
    decode_time: [:hostname, :source],
    idle_time: [:hostname],
    total_time: [:hostname, :source]
  ]

  @doc """
  Attaches `Appsignal.Ecto` to the Ecto telemetry channel configured in the
  application's configuration.
  """
  def attach do
    if Appsignal.Dependencies.match?(:ecto_sql, ">= 3.0.0"), do: attach_repos(), else: :ok
  end

  defp attach_repos do
    otp_app =
      :appsignal
      |> Application.get_env(:config, %{})
      |> Map.get(:otp_app, nil)

    repos = repos(otp_app)
    events = Enum.map(repos, &query_event(otp_app, &1))

    Appsignal.Telemetry.detach(__MODULE__, :persistent_term.get(@attached, []) -- events)
    Enum.each(repos, &attach(otp_app, &1))
    :persistent_term.put(@attached, events)
  end

  @doc """
  Attaches `Appsignal.Ecto` to the Ecto telemetry channel based on the passed
  `otp_app` and `repo`.
  """
  def attach(otp_app, repo) do
    __MODULE__
    |> Appsignal.Telemetry.attach(%{query_event(otp_app, repo) => &__MODULE__.handle_event/4})
    |> hd()
  end

  @doc """
  Detaches `Appsignal.Ecto` from every Ecto telemetry channel it is attached
  to.
  """
  def detach do
    :persistent_term.erase(@attached)
    events = for %{id: {__MODULE__, event}} <- :telemetry.list_handlers([]), do: event
    Appsignal.Telemetry.detach(__MODULE__, events)
  end

  defp query_event(otp_app, repo), do: telemetry_prefix(otp_app, repo) ++ [:query]

  defp repos(otp_app) do
    Application.get_env(:appsignal, :config, %{})[:ecto_repos] ||
      Application.get_env(otp_app, :ecto_repos) ||
      []
  end

  defp telemetry_prefix(otp_app, repo) do
    case otp_app
         |> Application.get_env(repo, [])
         |> Keyword.get(:telemetry_prefix) do
      prefix when is_list(prefix) ->
        prefix

      _ ->
        repo
        |> Module.split()
        |> Enum.map(&(&1 |> Macro.underscore() |> String.to_atom()))
    end
  end

  @doc false
  def handle_event(
        _event,
        %{total_time: total_time} = measurements,
        %{repo: repo, query: query} = metadata,
        _config
      ) do
    add_measurement_distributions(repo, measurements, metadata)
    do_handle_event(current_span(metadata), total_time, repo, query)
  end

  def handle_event(_event, _measurements, _metadata, _config), do: :ok

  defp add_measurement_distributions(repo, measurements, metadata) do
    repo_name = module_name(repo)
    hostname_tags = %{repo: repo_name, hostname: Appsignal.Utils.Hostname.hostname()}
    source_tags = source_tags(repo_name, metadata)

    Enum.each(@measurement_tag_modes, fn {key, modes} ->
      value = Map.get(measurements, key)

      if is_integer(value) do
        ms = native_to_milliseconds(value)
        metric = "ecto_#{key}"

        if :hostname in modes do
          @appsignal.add_distribution_value(metric, ms, hostname_tags)
        end

        if :source in modes and source_tags do
          @appsignal.add_distribution_value(metric, ms, source_tags)
        end
      end
    end)
  end

  defp source_tags(repo_name, %{source: source}) when is_binary(source) do
    %{repo: repo_name, source: source}
  end

  defp source_tags(_repo_name, _metadata), do: nil

  defp current_span(metadata) do
    # If a current span is already set in this process, use that instead
    # of the current span passed as part of the Ecto metadata.
    # This fixes an issue where, when a transaction takes place in a
    # parallel preload process, `handle_commit/3` and `handle_rollback/3`
    # would not close the span created by `handle_begin/3`, but the span's
    # parent.
    @tracer.current_span() || metadata[:options][:_appsignal_current_span]
  end

  defp do_handle_event(nil, _total_time, _repo, _query), do: nil

  defp do_handle_event(current_span, total_time, repo, query) do
    case query do
      "begin" -> handle_begin(current_span, total_time, repo)
      "commit" -> handle_commit(current_span, total_time, repo)
      "rollback" -> handle_rollback(current_span, total_time, repo)
      _ -> handle_query(current_span, total_time, repo, query)
    end
  end

  # Ecto emits no events of its own for a transaction: its `begin`, `commit`
  # and `rollback` arrive as query events. Repos can share a telemetry prefix,
  # and so the name of those events, so the transaction's span is kept under
  # its repo instead.
  defp handle_begin(current_span, total_time, repo) do
    time = :os.system_time()

    "http_request"
    |> @tracer.create_span(current_span, start_time: time - total_time)
    |> @span.set_name("Transaction #{module_name(repo)}")
    |> @span.set_attribute("appsignal:category", "transaction.ecto")
    |> then(&Appsignal.Telemetry.put_stacked_span({__MODULE__, :transaction, repo}, &1))
  end

  defp handle_commit(_current_span, total_time, repo) do
    close_transaction(repo, total_time, "Commit", "commit.ecto")
  end

  defp handle_rollback(_current_span, total_time, repo) do
    close_transaction(repo, total_time, "Rollback", "rollback.ecto")
  end

  defp close_transaction(repo, total_time, name, category) do
    case Appsignal.Telemetry.take_stacked_span({__MODULE__, :transaction, repo}) do
      nil ->
        nil

      transaction ->
        time = :os.system_time()

        "http_request"
        |> @tracer.create_span(transaction, start_time: time - total_time)
        |> @span.set_name("#{name} #{module_name(repo)}")
        |> @span.set_attribute("appsignal:category", category)
        |> @tracer.close_span(end_time: time)

        @tracer.close_all(transaction, end_time: time)
    end
  end

  defp handle_query(current_span, total_time, repo, query) do
    time = :os.system_time()

    "http_request"
    |> @tracer.create_span(current_span, start_time: time - total_time)
    |> @span.set_name("Query #{module_name(repo)}")
    |> @span.set_attribute("appsignal:category", "query.ecto")
    |> @span.set_sql(query)
    |> @tracer.close_span(end_time: time)
  end
end
