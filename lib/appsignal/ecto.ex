defmodule Appsignal.Ecto do
  @tracer Application.compile_env(:appsignal, :appsignal_tracer, Appsignal.Tracer)
  @span Application.compile_env(:appsignal, :appsignal_span, Appsignal.Span)
  @appsignal Application.compile_env(:appsignal, :appsignal, Appsignal)
  @attached {__MODULE__, :attached}
  @registered {__MODULE__, :registered}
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
    events = wanted_events()

    for event <- attached() -- events do
      :telemetry.detach({__MODULE__, event})
    end

    Enum.each(events, &attach_event/1)
    :persistent_term.put(@attached, events)
  end

  @doc """
  Attaches `Appsignal.Ecto` to the Ecto telemetry channel based on the passed
  `otp_app` and `repo`, for a repo that isn't in the `ecto_repos` config
  option. Like the repos in that option, it's attached only while AppSignal is
  active and `instrument_ecto` is on, including after a config reload.
  """
  def attach(otp_app, repo) do
    registered = registered()

    unless {otp_app, repo} in registered do
      :persistent_term.put(@registered, [{otp_app, repo} | registered])
    end

    if Appsignal.Config.active?() and Appsignal.Config.instrument_ecto?() do
      event = query_event(otp_app, repo)
      :persistent_term.put(@attached, Enum.uniq([event | attached()]))
      attach_event(event)
    else
      :ok
    end
  end

  @doc """
  Detaches `Appsignal.Ecto` from every Ecto telemetry channel it is attached
  to. Repos attached with `attach/2` are attached again the next time
  `attach/0` runs.
  """
  def detach do
    events = attached()
    :persistent_term.erase(@attached)

    for event <- events do
      :telemetry.detach({__MODULE__, event})
    end
  end

  @doc """
  Detaches `Appsignal.Ecto` from a repo attached with `attach/2`. A repo that
  is also in the `ecto_repos` config option stays attached.
  """
  def detach(otp_app, repo) do
    :persistent_term.put(@registered, List.delete(registered(), {otp_app, repo}))
    event = query_event(otp_app, repo)

    unless event in wanted_events() do
      :telemetry.detach({__MODULE__, event})
      :persistent_term.put(@attached, List.delete(attached(), event))
    end

    :ok
  end

  defp attach_event(event) do
    detach = :telemetry.detach({__MODULE__, event})
    attach = :telemetry.attach({__MODULE__, event}, event, &__MODULE__.handle_event/4, :ok)

    case {detach, attach} do
      {:ok, :ok} ->
        Appsignal.IntegrationLogger.debug("Appsignal.Ecto reattached to #{inspect(event)}")

        :ok

      {{:error, :not_found}, :ok} ->
        Appsignal.IntegrationLogger.debug("Appsignal.Ecto attached to #{inspect(event)}")

        :ok

      {_, {:error, _} = error} ->
        Appsignal.IntegrationLogger.warn(
          "Appsignal.Ecto not attached to #{inspect(event)}: #{inspect(error)}"
        )

        error
    end
  end

  defp wanted_events do
    otp_apps =
      :appsignal
      |> Application.get_env(:config, %{})
      |> Map.get(:otp_apps)
      |> List.wrap()

    otp_apps
    |> configured_repos()
    |> Kernel.++(registered())
    |> Enum.map(fn {otp_app, repo} -> query_event(otp_app, repo) end)
    |> Enum.uniq()
  end

  defp attached, do: :persistent_term.get(@attached, [])
  defp registered, do: :persistent_term.get(@registered, [])

  defp query_event(otp_app, repo), do: telemetry_prefix(otp_app, repo) ++ [:query]

  defp configured_repos(otp_apps) do
    case Application.get_env(:appsignal, :config, %{})[:ecto_repos] do
      nil ->
        for app <- otp_apps, repo <- Application.get_env(app, :ecto_repos) || [] do
          owner = if Application.get_env(app, repo), do: app, else: repo_otp_app(otp_apps, repo)
          {owner, repo}
        end

      repos ->
        Enum.map(repos, &{repo_otp_app(otp_apps, &1), &1})
    end
  end

  defp repo_otp_app(otp_apps, repo) do
    Enum.find(otp_apps, &Keyword.has_key?(Application.get_env(&1, repo, []), :telemetry_prefix)) ||
      Enum.find(otp_apps, List.first(otp_apps), &Application.get_env(&1, repo))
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

  defp handle_begin(current_span, total_time, repo) do
    time = :os.system_time()

    # Intentionally leave span open to be closed
    # by `handle_commit/3` or `handle_rollback/3`
    "http_request"
    |> @tracer.create_span(current_span, start_time: time - total_time)
    |> @span.set_name("Transaction #{module_name(repo)}")
    |> @span.set_attribute("appsignal:category", "transaction.ecto")
  end

  defp handle_commit(current_span, total_time, repo) do
    time = :os.system_time()

    "http_request"
    |> @tracer.create_span(current_span, start_time: time - total_time)
    |> @span.set_name("Commit #{module_name(repo)}")
    |> @span.set_attribute("appsignal:category", "commit.ecto")
    |> @tracer.close_span(end_time: time)

    # Close span created by `handle_begin/3`
    @tracer.close_span(current_span, end_time: time)
  end

  defp handle_rollback(current_span, total_time, repo) do
    time = :os.system_time()

    "http_request"
    |> @tracer.create_span(current_span, start_time: time - total_time)
    |> @span.set_name("Rollback #{module_name(repo)}")
    |> @span.set_attribute("appsignal:category", "rollback.ecto")
    |> @tracer.close_span(end_time: time)

    # Close span created by `handle_begin/3`
    @tracer.close_span(current_span, end_time: time)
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
