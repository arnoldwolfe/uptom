if Mix.env() in [:dev, :test] do
  defmodule Mix.Tasks.Credence do
    @moduledoc """
    Runs Credence semantic analysis against Elixir source files.

    By default, this analyzes changed and untracked `.ex` / `.exs` files relative
    to `HEAD`. Pass `--all` to analyze every tracked Elixir file.

        mix credence
        mix credence --all
        mix credence lib/uptom/monitoring.ex
    """

    @shortdoc "Run Credence semantic lint"

    use Mix.Task

    @requirements ["loadpaths"]

    @excluded_prefixes [
      "_build/",
      "deps/",
      "assets/node_modules/",
      "priv/static/",
      "tmp/",
      "vendor/"
    ]
    @excluded_files ["test/test_helper.exs"]
    @elixir_extensions [".ex", ".exs"]

    @self_source Path.relative_to_cwd(__ENV__.file)

    @impl true
    def run(args) do
      {opts, argv, invalid} =
        OptionParser.parse(args,
          strict: [all: :boolean],
          aliases: [a: :all]
        )

      if invalid != [] do
        Mix.raise("Invalid options: #{inspect(invalid)}")
      end

      files = files_to_analyze(opts, argv)

      if files == [] do
        Mix.shell().info("Credence: no Elixir files to analyze")
      else
        analyze_files(files)
      end
    end

    defp files_to_analyze(opts, argv) do
      cond do
        argv != [] ->
          argv

        Keyword.get(opts, :all, false) ->
          all_elixir_files()

        git_repo?() ->
          changed_elixir_files()

        true ->
          all_elixir_files()
      end
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.filter(&analyzable_file?/1)
    end

    defp analyze_files(files) do
      _ = Application.load(:credence)
      Logger.put_application_level(:credence, :warning)

      issues =
        try do
          for file <- files, issue <- analyze_file(file), do: {file, issue}
        after
          Logger.delete_application_level(:credence)
        end

      report(issues, length(files))
    end

    defp changed_elixir_files do
      (git_files(~w(diff --name-only --diff-filter=ACMRTUXB HEAD -- *.ex *.exs)) ++
         git_files(~w(ls-files --others --exclude-standard -- *.ex *.exs)))
      |> Enum.uniq()
    end

    defp all_elixir_files do
      if git_repo?() do
        git_files(~w(ls-files -- *.ex *.exs))
      else
        Path.wildcard("**/*.{ex,exs}")
      end
    end

    defp git_repo? do
      match?(
        {"true\n", 0},
        System.cmd("git", ~w(rev-parse --is-inside-work-tree), stderr_to_stdout: true)
      )
    end

    defp git_files(args) do
      case System.cmd("git", args, stderr_to_stdout: true) do
        {output, 0} -> String.split(output, "\n", trim: true)
        _ -> []
      end
    end

    defp analyzable_file?(path) do
      File.regular?(path) and elixir_file?(path) and path not in @excluded_files and
        not excluded_path?(path)
    end

    defp elixir_file?(path), do: String.ends_with?(path, @elixir_extensions)

    defp excluded_path?(path), do: Enum.any?(@excluded_prefixes, &String.starts_with?(path, &1))

    defp analyze_file(file) do
      source = File.read!(file)

      if String.ends_with?(file, ".exs") or Path.expand(file) == Path.expand(@self_source) do
        analyze_script(source)
      else
        Credence.analyze(source).issues
      end
    end

    defp analyze_script(source) do
      case Credence.Syntax.analyze(source) do
        [] -> Credence.Pattern.analyze(source)
        issues -> issues
      end
    end

    defp report([], file_count) do
      Mix.shell().info("Credence analyzed #{file_count} Elixir file(s); found no issues.")
    end

    defp report(issues, _file_count) do
      file_count =
        issues
        |> MapSet.new(fn {file, _issue} -> file end)
        |> MapSet.size()

      Mix.shell().error("Credence found #{length(issues)} issue(s) in #{file_count} file(s):")

      Enum.each(issues, fn {file, issue} ->
        line = get_in(issue.meta, [:line]) || 1
        message = issue.message |> String.replace(~r/\s+/, " ") |> String.trim()
        Mix.shell().error("#{file}:#{line}: #{issue.rule}: #{message}")
      end)

      Mix.raise("Credence analysis failed")
    end
  end
end
