defmodule AppsignalTest.Chaos.Tree do
  @moduledoc """
  Walks AppSignal's supervision tree and the trees of the OpenTelemetry
  applications that run outside it, in the VM a chaos case boots, so that the
  chaos tests cover every process those trees hold, including ones added after
  the tests were written.

  A child that its supervisor lists as a worker but that runs a supervisor, as
  Finch does, is walked too.

  A dynamic supervisor's children are not asked about: Elixir's
  `DynamicSupervisor` crashes on `:supervisor.get_childspec/2`.

  A process is named by its path: the ids of the supervisors above it and its
  own id, as strings. A child without an id, as a dynamic supervisor's, is
  named by its module and its position among its siblings.
  """

  @doc """
  Every process in the trees, supervisors before their children, as maps with
  `:path`, `:name` (its registered name or module), `:type`, `:restart`,
  `:group` (`"collector"` for the OpenTelemetry branches and the keeper,
  `"appsignal"` otherwise) and `:pid`.
  """
  def processes do
    Enum.flat_map(roots(), fn {path, pid, group} ->
      [process(path, pid, :supervisor, :permanent, group) | children(path, pid, group)]
    end)
  end

  @doc "The process at `path` now, or nil."
  def whereis(path) do
    Enum.find_value(processes(), fn process -> process.path == path && process.pid end)
  end

  defp roots do
    appsignal =
      case Process.whereis(Appsignal.Supervisor) do
        nil -> []
        pid -> [{["Appsignal.Supervisor"], pid, "appsignal"}]
      end

    appsignal ++ opentelemetry_roots()
  end

  defp opentelemetry_roots do
    for {app, _description, _vsn} <- started_applications(),
        String.starts_with?(Atom.to_string(app), "opentelemetry"),
        pid = top_supervisor(app),
        is_pid(pid),
        do: {["application #{app}"], pid, "collector"}
  end

  defp started_applications do
    :application.which_applications(1_000)
  catch
    :exit, _reason -> []
  end

  defp top_supervisor(app) do
    case :application_controller.get_master(app) do
      :undefined -> nil
      master -> elem(:application_master.get_child(master), 0)
    end
  catch
    :exit, _reason -> nil
  end

  defp children(path, supervisor, group) do
    supervisor
    |> which_children()
    |> Enum.with_index()
    |> Enum.flat_map(fn {{id, pid, type, modules}, index} ->
      child_path = path ++ [segment(id, modules, index)]
      child_group = if collector?(path, id), do: "collector", else: group

      case pid do
        pid when is_pid(pid) ->
          restart = restart(supervisor, id)
          process = process(child_path, pid, type, restart, child_group)

          if supervisor?(type, pid) do
            [process | children(child_path, pid, child_group)]
          else
            [process]
          end

        _not_running ->
          []
      end
    end)
  end

  defp supervisor?(:supervisor, _pid), do: true

  defp supervisor?(_type, pid) do
    case Process.info(pid, :dictionary) do
      {:dictionary, dictionary} -> match?({:supervisor, _, _}, dictionary[:"$initial_call"])
      nil -> false
    end
  end

  defp collector?(["Appsignal.Supervisor"], id) do
    id == Appsignal.OpenTelemetry.Keeper or id in Appsignal.OpenTelemetry.Keeper.branches()
  end

  defp collector?(_path, _id), do: false

  defp which_children(supervisor) do
    Supervisor.which_children(supervisor)
  catch
    :exit, _reason -> []
  end

  defp restart(_supervisor, :undefined), do: :unknown

  defp restart(supervisor, id) do
    case :supervisor.get_childspec(supervisor, id) do
      {:ok, %{restart: restart}} -> restart
      _ -> :unknown
    end
  catch
    :exit, _reason -> :unknown
  end

  defp segment(:undefined, modules, index), do: "#{inspect(modules)}[#{index}]"
  defp segment(id, _modules, _index), do: inspect(id)

  defp process(path, pid, type, restart, group) do
    %{
      path: path,
      name: name(pid, List.last(path)),
      type: type,
      restart: restart,
      group: group,
      pid: pid
    }
  end

  defp name(pid, segment) do
    case Process.info(pid, :registered_name) do
      {:registered_name, name} when is_atom(name) and name != [] -> inspect(name)
      _ -> segment
    end
  end
end
