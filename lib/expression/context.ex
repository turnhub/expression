defmodule Expression.Context do
  @moduledoc """

  A helper module for creating a context that can be
  used with Expression.Eval.

  ## Plain map context

  `new/2` returns a plain map. By default it preserves original key
  casing (variable lookup is case-insensitive at evaluation time) and
  leaves string values untouched. Atom keys are stringified.

    iex> Expression.Context.new(%{foo: "bar"})
    %{"foo" => "bar"}
    iex> Expression.Context.new(%{FOO: "bar"})
    %{"FOO" => "bar"}
    iex> Expression.Context.new(%{foo: %{bar: "baz"}})
    %{"foo" => %{"bar" => "baz"}}
    iex> Expression.Context.new(%{Foo: %{Bar: "baz"}})
    %{"Foo" => %{"Bar" => "baz"}}
    iex> Expression.Context.new(%{foo: %{bar: 1}})
    %{"foo" => %{"bar" => 1}}
    iex> Expression.Context.new(%{date: "2020-12-13T23:34:45"})
    %{"date" => "2020-12-13T23:34:45"}
    iex> Expression.Context.new(%{boolean: "true"})
    %{"boolean" => "true"}
    iex> Expression.Context.new(%{float: 1.234})
    %{"float" => 1.234}

  Pass `lowercase_keys: true` and/or `coerce_strings: true` to opt in
  to v2-style normalization:

    iex> Expression.Context.new(%{FOO: "bar"}, lowercase_keys: true)
    %{"foo" => "bar"}
    iex> Expression.Context.new(%{date: "2020-12-13T23:34:45"}, coerce_strings: true)
    %{"date" => ~U[2020-12-13 23:34:45.0Z]}
    iex> Expression.Context.new(%{boolean: "true"}, coerce_strings: true)
    %{"boolean" => true}
    iex> Expression.Context.new(%{mixed: ["2020-12-13T23:34:45", 1, "true", "binary"]}, coerce_strings: true)
    %{"mixed" => [~U[2020-12-13 23:34:45.0Z], 1, true, "binary"]}

  ## Options

  `new/2` accepts the following options:

    * `:lowercase_keys` - when `true`, all keys are lowercased. Default
      is `false`. Variable lookup remains case-insensitive at evaluation
      time regardless of this setting.
    * `:coerce_strings` - when `true`, string values are auto-parsed to
      their typed equivalents (dates, booleans, numbers). Default is
      `false`.

  ## Structured context with private state

  `build/2` returns an `%Expression.Context{}` struct that separates
  user-visible variables from callback-private state.

  Variable resolution (`@foo`) only reads from `vars`.
  Callbacks receive the full struct and can access `private` for
  trusted data (database records, tokens, internal IDs) that
  expression authors must not be able to read.

    iex> ctx = Expression.Context.build(%{name: "Jane"}, private: %{number: %{uuid: "abc"}})
    iex> ctx.vars["name"]
    "Jane"
    iex> ctx.private
    %{number: %{uuid: "abc"}}

  ## Lazy roots

  A lazy root is a variable name whose value is not held in `vars`. When an
  expression reads a path that starts at a lazy root, the evaluator hands the
  whole path to a resolver function instead of walking an in-memory map. This
  lets a caller back a variable with a data store and fetch only what an
  expression reads, at the moment it reads it.

  Register lazy roots with the `:lazy` option of `build/2`, as a map of root
  name to resolver. They only exist on the struct context; a plain map context
  has no lazy roots.

    iex> clinics = [%{"city" => "Cape Town"}, %{"city" => "Durban"}]
    iex> resolver = fn "global", [{:attribute, "clinics"}, {:key, index}, {:attribute, "city"}], _context ->
    ...>   {:ok, Enum.at(clinics, index)["city"]}
    ...> end
    iex> context = Expression.Context.build(%{}, lazy: %{"global" => resolver})
    iex> Expression.evaluate_as_string!("The clinic is in @global.clinics[1].city", context)
    "The clinic is in Durban"

  ### The resolver contract

  A resolver (`t:resolver/0`) receives three arguments: the root name, the
  path as a list of segments (`t:segment/0`), and the full context struct.

    * `.name` arrives as `{:attribute, "name"}`.
    * `.123` arrives as `{:attribute, "123"}`: a literal in attribute position
      is a string key, as it is for in-memory variables.
    * `[expr]` arrives as `{:key, value}`, where `value` is `expr` already
      evaluated against the full context, so `[contact.row]` arrives as the
      row's value. A numeric key is truncated to an integer.
    * The root on its own, `@global`, arrives with an empty path.

  The resolver is called exactly once for each path, with the longest chain. It
  is never called for a prefix of a longer path. If a key expression refers to
  a variable that does not exist, the resolver is not called and the path
  evaluates to `nil`.

  Results are not cached: a path that appears twice is resolved twice. A caller
  that wants memoisation does it inside the resolver.

  ### Return values

    * `{:ok, value}` - `value` is the result of the whole path.
    * `{:ok, value, remaining}` - the resolver consumed part of the path. The
      `remaining` segments are applied to `value` in memory, with the same
      rules as for ordinary variables.
    * `:not_found` - the path does not exist. It evaluates like an unknown
      variable: `nil` through `Expression.evaluate!/4`, and rendered back as
      text through `Expression.evaluate_as_string!/4`.
    * `{:error, reason}` - raises `Expression.Error` with `type: :eval`.

  An exception raised inside the resolver propagates unchanged.

    iex> resolver = fn
    ...>   "global", [{:attribute, "config"} | remaining], _context ->
    ...>     {:ok, %{"name" => "Clinic finder"}, remaining}
    ...>   "global", _path, _context ->
    ...>     :not_found
    ...> end
    iex> context = Expression.Context.build(%{}, lazy: %{"global" => resolver})
    iex> Expression.evaluate!("@global.config.name", context)
    "Clinic finder"
    iex> Expression.evaluate!("@global.unknown", context)
    nil
    iex> Expression.evaluate_as_string!("@global.unknown", context)
    "@global.unknown"

  ### Names and case

  Root names are compared with exact string equality against the name the
  parser produced. The parser currently lowercases every variable name, so
  register roots in lowercase: `"global"`, not `"Global"`. If a name is both in
  `vars` and in `lazy`, the lazy root wins.

  The library applies no case rule to segments. It passes names exactly as the
  parser produced them and the resolver decides how to match. While the parser
  lowercases, `@global.Config.ClinicName` reaches the resolver as
  `{:attribute, "config"}` and `{:attribute, "clinicname"}`. Expressions are
  moving towards case-sensitive names; when the parser stops lowercasing,
  resolvers will receive the original case with no change to this feature.

  """

  defstruct vars: %{}, private: %{}, lazy: %{}

  @typedoc """
  One step of a path below a lazy root.

  `{:attribute, name}` is a `.name` step. `{:key, value}` is a `[expr]` step,
  carrying the evaluated value of `expr`.
  """
  @type segment :: {:attribute, String.t()} | {:key, term()}

  @typedoc """
  Resolves a path below a lazy root. See the "Lazy roots" section of the
  module documentation for the contract.
  """
  @type resolver ::
          (root :: String.t(), path :: [segment()], context :: t() ->
             {:ok, term()}
             | {:ok, term(), remaining :: [segment()]}
             | :not_found
             | {:error, term()})

  @type t :: %__MODULE__{
          vars: map(),
          private: map(),
          lazy: %{optional(String.t()) => resolver()}
        }

  @spec new(map, Keyword.t() | nil) :: map
  def new(ctx, opts \\ [])

  def new(%__MODULE__{} = ctx, _opts), do: ctx

  def new(ctx, opts) when is_map(ctx) do
    lowercase? = Keyword.get(opts, :lowercase_keys, false)

    ctx
    |> Enum.map(if lowercase?, do: &downcase_string_key/1, else: &stringify_key/1)
    |> Enum.map(&iterate(&1, opts))
    |> Enum.into(%{})
  end

  @doc """
  Build a structured context with separate variable and private state compartments.

  Variable resolution (`@foo`) only reads from `vars`. Callbacks receive the
  full struct and can access `private` for trusted data that expression authors
  must not be able to read.

  ## Options

    * `:private` - a map of callback-only data (default: `%{}`)
    * `:lazy` - a map of root name to `t:resolver/0` (default: `%{}`). A path
      that starts at one of these names is handed to its resolver instead of
      being read from `vars`. Names must be lowercase while the parser
      lowercases variable names. See the "Lazy roots" section of the module
      documentation.

  Any other options are passed through to `new/2` for variable normalization.

  ## Examples

      iex> ctx = Expression.Context.build(%{name: "Jane"}, private: %{token: "secret"})
      iex> ctx.vars["name"]
      "Jane"
      iex> ctx.private.token
      "secret"

      iex> resolver = fn "global", [{:attribute, name}], _context -> {:ok, String.upcase(name)} end
      iex> ctx = Expression.Context.build(%{name: "Jane"}, lazy: %{"global" => resolver})
      iex> Map.keys(ctx.lazy)
      ["global"]
      iex> Expression.evaluate_as_string!("@name reads @global.hello", ctx)
      "Jane reads HELLO"

      iex> Expression.Context.build(%{}).lazy
      %{}

  """
  @spec build(map, Keyword.t()) :: t
  def build(vars, opts \\ []) when is_map(vars) do
    {private, opts} = Keyword.pop(opts, :private, %{})
    {lazy, context_opts} = Keyword.pop(opts, :lazy, %{})

    %__MODULE__{
      vars: new(vars, context_opts),
      private: private,
      lazy: lazy
    }
  end

  defp downcase_string_key({key, value}), do: {String.downcase(to_string(key)), value}
  defp stringify_key({key, value}), do: {to_string(key), value}

  defp coerce_strings?(opts), do: Keyword.get(opts, :coerce_strings, false)

  defp iterate({key, value}, opts) when is_map(value) or is_list(value) do
    {key, evaluate!(value, opts)}
  end

  # Implicitly convert the string "0" as a number
  defp iterate({key, "0"}, opts) do
    if coerce_strings?(opts), do: {key, 0}, else: {key, "0"}
  end

  defp iterate({key, value}, opts) when is_binary(value) do
    cond do
      not coerce_strings?(opts) ->
        {key, value}

      # Prevent implicitly converting numbers starting with a zero
      # Only allows strings fully made of digits or decimals
      String.starts_with?(value, "0") and String.match?(value, ~r/^\d+(\.\d+)?$/) ->
        {key, value}

      true ->
        {key, evaluate!(value, opts)}
    end
  end

  defp iterate({key, value}, _), do: {key, value}

  defp evaluate!(ctx, opts) when is_map(ctx) and not is_struct(ctx) do
    new(ctx, opts)
  end

  defp evaluate!(ctx, opts) when is_list(ctx) do
    Enum.map(ctx, &evaluate!(&1, opts))
  end

  defp evaluate!(binary, _) when is_binary(binary) do
    case Expression.Parser.literal(binary) do
      {:ok, [{:literal, literal}], "", _, _, _} -> literal
      # when we're not parsing the full literal
      {:ok, [{:literal, _literal}], _, _, _, _} -> binary
      # when we're getting something entirely unexpected
      {:error, _reason, _, _, _, _} -> binary
    end
  rescue
    ArgumentError -> binary
  end

  defp evaluate!(value, _), do: value
end
