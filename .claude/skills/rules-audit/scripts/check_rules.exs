# Flags candidates for the hand-checked CLAUDE.md style rules that Credo
# can't check. Every hit is a *candidate*: the skill decides which are real
# violations and which fall under a documented exception.
#
# Usage (from backend/):
#   elixir ../.claude/skills/rules-audit/scripts/check_rules.exs [--base REF] FILE...
#
# With --base, only hits on lines changed since REF (e.g. origin/main) are
# reported, plus everything in untracked files. Without it, whole files.
#
# Rules checked (names match the report):
#   nested-case      a `case` inside another case/with/if in the same function
#   nested-calls     f(g(x)) where x flows through each call's first argument
#   defp-order       a public def/defmacro, or a test/describe, after a defp
#   ecto-in-web      Repo / Ecto.Query / Ecto.Changeset in lib/vet_clinic_web/
#   unaliased-module a multi-part module name written out in full 2+ times
#   alias-grouping   separate aliases sharing a parent: use `alias Parent.{A, B}`
#   alias-order      a VetClinic alias before an external one, or no blank line
#                    between the external and VetClinic groups
#   schema-fields    cast/validate_required given a literal field list instead
#                    of a `~w[]a` module attribute

defmodule RulesAudit do
  @not_calls ~w(|> & = when . __aliases__ @ {} %{} % <<>> fn case cond if unless with for
    assert refute assert_receive refute_receive assert_raise assert_received refute_received
    describe test setup setup_all def defp defdelegate defmodule defmacro defmacrop defstruct
    defimpl defprotocol defoverridable do quote unquote :: and or not in
    == != === !== =~ < > <= >= + - * / <> ++ -- .. ! && || ^ \\\\ __block__ -> raise reraise try catch rescue
    import alias require use doc spec type typep opaque impl moduledoc desc field schema embedded_schema
    belongs_to has_many has_one many_to_many embeds_one embeds_many timestamps
    get post put patch delete pipe_through scope pipeline plug forward
    object input_object enum value arg resolve middleware query mutation subscription
    import_types interface union scalar non_null list_of config trigger)a

  @branching [:case, :with, :if, :unless]
  @app_roots [:VetClinic, :VetClinicWeb, :__MODULE__]

  def run(argv) do
    {opts, paths, _} = OptionParser.parse(argv, strict: [base: :string])

    hits =
      paths
      |> Enum.flat_map(&check_file/1)
      |> only_changed(opts[:base])

    Enum.each(hits, fn {rule, path, line, detail} -> IO.puts("#{rule}\t#{path}:#{line}\t#{detail}") end)
    IO.puts(:stderr, "#{length(hits)} candidate(s) in #{length(paths)} file(s)")
  end

  defp only_changed(hits, nil), do: hits

  defp only_changed(hits, base) do
    changed = Map.new(Enum.uniq(Enum.map(hits, &elem(&1, 1))), &{&1, changed_lines(&1, base)})
    Enum.filter(hits, fn {_rule, path, line, _} -> changed[path] == :all or line in changed[path] end)
  end

  # Line numbers added or changed since `base`, or :all for untracked files.
  defp changed_lines(path, base) do
    {tracked, 0} = System.cmd("git", ["ls-files", "--", path])

    if tracked == "" do
      :all
    else
      {diff, _} = System.cmd("git", ["diff", "-U0", base, "--", path])

      ~r/^@@ -\S+ \+(\d+)(?:,(\d+))? @@/m
      |> Regex.scan(diff)
      |> Enum.flat_map(fn
        [_, start] -> [String.to_integer(start)]
        [_, _start, "0"] -> []
        [_, start, count] -> Enum.to_list(String.to_integer(start)..(String.to_integer(start) + String.to_integer(count) - 1))
      end)
    end
  end

  defp check_file(path) do
    case File.read(path) do
      {:ok, source} ->
        check_source(source, path)

      {:error, reason} ->
        IO.puts(:stderr, "skipping #{path}: #{:file.format_error(reason)}")
        []
    end
  end

  defp check_source(source, path) do
    case Code.string_to_quoted(source, columns: true) do
      {:ok, ast} ->
        nested_case(ast, path) ++
          nested_calls(ast, path) ++
          module_hits(ast, source, path) ++
          ecto_in_web(source, path) ++
          unaliased_modules(ast, path) ++
          schema_fields(ast, path)

      {:error, _} ->
        [{"parse-error", path, 0, "could not parse"}]
    end
  end

  # --- nested-case -----------------------------------------------------------

  defp nested_case(ast, path) do
    {_ast, {_stack, hits}} = Macro.traverse(ast, {[], []}, &enter_branch/2, &leave_branch/2)

    Enum.map(Enum.reverse(hits), fn {line, outer} ->
      {"nested-case", path, line, "case inside #{outer}"}
    end)
  end

  defp enter_branch({kind, meta, _} = node, {stack, hits}) when kind in [:def, :defp, :fn] do
    {node, {[{:boundary, meta} | stack], hits}}
  end

  defp enter_branch({kind, meta, _} = node, {stack, hits}) when kind in @branching do
    hits =
      case {kind, enclosing_branch(stack)} do
        {:case, outer} when outer != nil -> [{meta[:line], outer} | hits]
        _ -> hits
      end

    {node, {[{kind, meta} | stack], hits}}
  end

  defp enter_branch(node, acc), do: {node, acc}

  defp leave_branch({kind, _, _} = node, {[_ | stack], hits})
       when kind in [:def, :defp, :fn] or kind in @branching,
       do: {node, {stack, hits}}

  defp leave_branch(node, acc), do: {node, acc}

  defp enclosing_branch(stack) do
    Enum.reduce_while(stack, nil, fn
      {:boundary, _}, _ -> {:halt, nil}
      {kind, _}, _ -> {:halt, kind}
    end)
  end

  # --- nested-calls ----------------------------------------------------------

  defp nested_calls(ast, path) do
    {_, hits} =
      Macro.prewalk(ast, [], fn
        # The right side of a pipe gets the value as its first argument, so
        # its first *written* argument is really the second: not a nesting.
        {:|>, meta, [left, right]}, acc ->
          {{:|>, meta, [left, mark_piped(right)]}, acc}

        node, acc ->
          {node, nested_call_hit(node, path, acc)}
      end)

    Enum.reverse(hits)
  end

  defp nested_call_hit(node, path, acc) do
    with true <- call?(node),
         {outer, meta, [inner | _]} <- name_meta_args(node),
         false <- Keyword.get(meta, :piped, false),
         true <- call?(inner),
         {inner_name, _, [value | _]} <- name_meta_args(inner),
         true <- data_value?(value) do
      [{"nested-calls", path, meta[:line], "#{outer}(#{inner_name}(...), ...)"} | acc]
    else
      _ -> acc
    end
  end

  defp mark_piped({name, meta, args}) when is_list(meta), do: {name, [{:piped, true} | meta], args}
  defp mark_piped(other), do: other

  # A variable, field access (`pet.owner_id`) or bracket access (`opts[:key]`):
  # data flowing through the calls. Literals are excluded on purpose: builders
  # called on literals are an allowed exception in CLAUDE.md.
  defp data_value?({name, _, ctx}) when is_atom(name) and is_atom(ctx), do: true
  defp data_value?({{:., _, [_, field]}, meta, []}) when is_atom(field), do: Keyword.get(meta, :no_parens, false)
  defp data_value?({{:., _, [Access, :get]}, meta, [_, _]}), do: Keyword.get(meta, :from_brackets, false)
  defp data_value?(_), do: false

  defp name_meta_args({{:., _, [mod, fun]}, meta, args}), do: {"#{Macro.to_string(mod)}.#{fun}", meta, args}
  defp name_meta_args({name, meta, args}), do: {to_string(name), meta, args}

  # String interpolation compiles to a hidden Kernel.to_string/1 call, and
  # `opts[:key]` to a hidden Access.get/2 call: neither is a written call.
  defp call?({{:., _, [_, fun]}, meta, args}) when is_atom(fun) and is_list(args),
    do:
      not Keyword.get(meta, :no_parens, false) and not Keyword.has_key?(meta, :from_interpolation) and
        not Keyword.get(meta, :from_brackets, false)

  defp call?({name, _, args}) when is_atom(name) and is_list(args),
    do: name not in @not_calls and not String.starts_with?(Atom.to_string(name), "sigil_")

  defp call?(_), do: false

  # --- per-module rules: defp-order, alias-grouping, alias-order --------------

  defp module_hits(ast, source, path) do
    lines = source |> String.split("\n") |> List.to_tuple()

    {_, hits} =
      Macro.prewalk(ast, [], fn
        {:defmodule, _, [_, [do: body]]} = node, acc ->
          exprs = block_exprs(body)
          {node, acc ++ order_hits(exprs, path) ++ alias_hits(exprs, lines, path)}

        node, acc ->
          {node, acc}
      end)

    hits
  end

  defp block_exprs({:__block__, _, exprs}), do: exprs
  defp block_exprs(single), do: [single]

  # defp-order: a public def after a defp, and in tests a test/describe after
  # a defp (helpers go after the last test).
  defp order_hits(exprs, path) do
    {_, hits} =
      Enum.reduce(exprs, {false, []}, fn
        {kind, _, _}, {_seen, hits} when kind in [:defp, :defmacrop] ->
          {true, hits}

        {kind, meta, [head | _]}, {true, hits} when kind in [:def, :defmacro] ->
          {true, hits ++ [{"defp-order", path, meta[:line], "public #{fun_name(head)} after a defp"}]}

        {kind, meta, [name | _]}, {true, hits} when kind in [:test, :describe] ->
          {true, hits ++ [{"defp-order", path, meta[:line], "#{kind} #{inspect(name)} after a defp"}]}

        _, acc ->
          acc
      end)

    hits
  end

  defp fun_name({:when, _, [head | _]}), do: fun_name(head)
  defp fun_name({name, _, args}) when is_atom(name), do: "#{name}/#{length(List.wrap(args))}"
  defp fun_name(_), do: "function"

  # Each top-level alias as {line, parent, child_or_children, root}.
  defp aliases(exprs) do
    Enum.flat_map(exprs, fn
      # alias Parent.{A, B}
      {:alias, meta, [{{:., _, [{:__aliases__, _, parent}, :{}]}, _, children}]} ->
        [{meta[:line], parent, :group, Enum.map(children, &alias_parts/1)}]

      # alias A.B.C (an `as:` alias stands alone, so it's left out of grouping)
      {:alias, meta, [{:__aliases__, _, parts}]} when length(parts) >= 2 ->
        [{meta[:line], Enum.drop(parts, -1), :single, [[List.last(parts)]]}]

      {:alias, meta, [{:__aliases__, _, parts} | _]} ->
        [{meta[:line], parts, :as, []}]

      _ ->
        []
    end)
  end

  defp alias_parts({:__aliases__, _, parts}), do: parts
  defp alias_parts(other), do: [Macro.to_string(other)]

  defp alias_hits(exprs, lines, path) do
    all = aliases(exprs)
    grouping_hits(all, path) ++ alias_order_hits(exprs, lines, path)
  end

  # alias-grouping: two or more aliases with the same parent, at least one
  # of them written on its own.
  defp grouping_hits(aliases, path) do
    aliases
    |> Enum.reject(fn {_, _, kind, _} -> kind == :as end)
    |> Enum.group_by(fn {_, parent, _, _} -> parent end)
    |> Enum.filter(fn {_parent, entries} ->
      length(entries) >= 2 and Enum.any?(entries, fn {_, _, kind, _} -> kind == :single end)
    end)
    |> Enum.map(fn {parent, entries} ->
      [{_, _, _, _} | rest] = Enum.sort(entries)
      {line, _, _, _} = hd(rest)
      children = entries |> Enum.flat_map(fn {_, _, _, kids} -> kids end) |> Enum.map(&Enum.join(&1, ".")) |> Enum.sort()

      {"alias-grouping", path, line, "#{length(entries)} aliases under #{Enum.join(parent, ".")}: alias #{Enum.join(parent, ".")}.{#{Enum.join(children, ", ")}}"}
    end)
    |> Enum.sort_by(&elem(&1, 2))
  end

  # alias-order: within each run of consecutive aliases, external ones come
  # first, then app ones, with a blank line between the two groups.
  defp alias_order_hits(exprs, lines, path) do
    exprs
    |> Enum.chunk_by(&match?({:alias, _, _}, &1))
    |> Enum.filter(&match?([{:alias, _, _} | _], &1))
    |> Enum.flat_map(fn run -> run_order_hits(run, lines, path) end)
  end

  defp run_order_hits(run, lines, path) do
    entries = Enum.map(run, fn {:alias, meta, [target | _]} -> {meta[:line], app_alias?(target), alias_name(target)} end)

    misplaced =
      entries
      |> Enum.drop_while(fn {_, app?, _} -> not app? end)
      |> Enum.reject(fn {_, app?, _} -> app? end)
      |> Enum.map(fn {line, _, name} -> {"alias-order", path, line, "external alias #{name} after a VetClinic alias"} end)

    gap =
      entries
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.filter(fn [{_, prev_app?, _}, {line, app?, _}] ->
        not prev_app? and app? and String.trim(elem(lines, line - 2)) != ""
      end)
      |> Enum.map(fn [_, {line, _, name}] ->
        {"alias-order", path, line, "no blank line before #{name}, the first VetClinic alias"}
      end)

    misplaced ++ gap
  end

  defp app_alias?({{:., _, [target, :{}]}, _, _}), do: app_alias?(target)
  defp app_alias?({:__aliases__, _, [root | _]}), do: root in @app_roots or match?({:__MODULE__, _, _}, root)
  defp app_alias?(_), do: false

  defp alias_name({{:., _, [target, :{}]}, _, _}), do: alias_name(target) <> ".{...}"
  defp alias_name(target), do: Macro.to_string(target)

  # --- ecto-in-web ------------------------------------------------------------

  @ecto_in_web ~r/\b(Repo\.|Ecto\.Query|Ecto\.Changeset|%Ecto\.Changeset\{)/

  defp ecto_in_web(source, path) do
    if web_file?(path) do
      source
      |> String.split("\n")
      |> Enum.with_index(1)
      |> Enum.filter(fn {line, _} -> Regex.match?(@ecto_in_web, line) and not comment?(line) end)
      |> Enum.map(fn {line, n} -> {"ecto-in-web", path, n, String.trim(line)} end)
    else
      []
    end
  end

  defp web_file?(path), do: String.match?(path, ~r{(^|/)lib/vet_clinic_web(/|\.ex$)})
  defp comment?(line), do: String.match?(line, ~r/^\s*#/)

  # --- schema-fields ----------------------------------------------------------

  # Changeset fields belong in `~w[]a` module attributes (`@fields`,
  # `@required_fields`), not literal lists in the call.
  defp schema_fields(ast, path) do
    {_, hits} =
      Macro.prewalk(ast, [], fn node, acc ->
        case field_call(node) do
          {fun, meta, args} ->
            if Enum.any?(args, &literal_fields?/1),
              do: {node, [{"schema-fields", path, meta[:line], "#{fun} with a literal field list"} | acc]},
              else: {node, acc}

          nil ->
            {node, acc}
        end
      end)

    Enum.reverse(hits)
  end

  defp field_call({fun, meta, args}) when fun in [:cast, :validate_required] and is_list(args), do: {fun, meta, args}

  defp field_call({{:., _, [{:__aliases__, _, [:Ecto, :Changeset]}, fun]}, meta, args})
       when fun in [:cast, :validate_required] and is_list(args),
       do: {fun, meta, args}

  defp field_call(_), do: nil

  defp literal_fields?([_ | _] = list), do: Enum.all?(list, &is_atom/1)
  defp literal_fields?({:sigil_w, _, _}), do: true
  defp literal_fields?(_), do: false

  # --- unaliased-module ---------------------------------------------------------

  # Route targets in the router are scope-relative (`SpaController`), not
  # modules you'd alias.
  defp unaliased_modules(ast, path) do
    {uses, _} = if Path.basename(path) == "router.ex", do: {[], nil}, else: collect(ast, [])

    uses
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.filter(fn {_name, lines} -> length(lines) >= 2 end)
    |> Enum.map(fn {name, lines} ->
      {"unaliased-module", path, Enum.min(lines), "#{name} written out #{length(lines)} times"}
    end)
    |> Enum.sort_by(&elem(&1, 2))
  end

  # Walks the AST collecting multi-part module names, skipping the module's
  # own name, alias/import/use/require targets and quote blocks.
  defp collect({:defmodule, _, [_name, body]}, acc), do: collect(body, acc)
  defp collect({kind, _, _}, acc) when kind in [:alias, :import, :use, :require, :quote], do: {acc, nil}

  defp collect({:__aliases__, meta, parts}, acc) when is_list(parts) do
    if length(parts) >= 2 and Enum.all?(parts, &is_atom/1),
      do: {[{Enum.join(parts, "."), meta[:line]} | acc], nil},
      else: {acc, nil}
  end

  defp collect({left, _, right}, acc) do
    {acc, _} = collect(left, acc)
    collect(right, acc)
  end

  defp collect(list, acc) when is_list(list),
    do: Enum.reduce(list, {acc, nil}, fn item, {acc, _} -> collect(item, acc) end)

  defp collect({left, right}, acc) do
    {acc, _} = collect(left, acc)
    collect(right, acc)
  end

  defp collect(_other, acc), do: {acc, nil}
end

RulesAudit.run(System.argv())
