# Expression

An Elixir library implementing the [FLOIP Expressions](https://floip.gitbook.io/flow-specification/expressions) language.

```elixir
iex(1)> Expression.evaluate!("Hello @name", %{
...(1)>   "name" => "World"
...(1)> })
["Hello ", "World"]

iex(2)> Expression.evaluate("Hello @contact.name", %{
...(2)>   "contact" => %{
...(2)>     "name" => "peter"
...(2)>   }
...(2)> })
{:ok, ["Hello ", "peter"]}

iex(6)> Expression.evaluate("Hello @contact.name, you were born in @(YEAR(contact.birthday))", %{
...(6)>   "contact" => %{
...(6)>     "name" => "mary",
...(6)>     "birthday" => "1920-02-02T00:00:00"
...(6)>   }
...(6)> })
{:ok, ["Hello ", "mary", ", you were born in ", 1920]}

iex(7)> Expression.evaluate("Hello @PROPER(contact.name)", %{
...(7)>   "contact" => %{
...(7)>     "name" => "peter rabbit"
...(7)>   }
...(7)> })
{:ok, ["Hello ", "Peter Rabbit"]}

ex(8)> Expression.evaluate("Your next appointment is @(EDATE(contact.appointment, 1))", %{
...(8)>   "contact" => %{
...(8)>     "appointment" => DateTime.utc_now()
...(8)>   }
...(8)> })
{:ok, ["Your next appointment is ", ~U[2022-06-25 08:39:51.730780Z]]}

iex(9)> Expression.evaluate("Your next appointment is @(DATEVALUE(EDATE(contact.appointment, 1), \"%Y-%m-%d\"))", %{
...(9)>   "contact" => %{
...(9)>     "appointment" => "2020-12-13T23:35:55"
...(9)>   }
...(9)> })
{:ok, ["Your next appointment is ", "2021-01-13"]}


iex(10)> Expression.evaluate("Dear @IF(contact.gender = 'M', 'Sir', 'Client')", %{
...(10)>   "contact" => %{
...(10)>     "gender" => "O"
...(10)>   }
...(10)> })
{:ok, ["Dear ", "Client"]}
```

The values of each chunk (either text or expression) is in the list returned by evaluate.
The return values of Expressions are typed. The types are documented below under _Types_.

If you're looking for a shorthand to convert these to a single string output use `Expression.evaluate_as_string!/3`.

```elixir
iex(11)> Expression.evaluate_as_string!("Your next appointment is @(DATEVALUE(EDATE(contact.appointment, 1), \"%Y-%m-%d\"))", %{
...(11)>   "contact" => %{
...(11)>     "appointment" => "2020-12-13T23:35:55"
...(11)>   }
...(11)> })
"Your next appointment is 2021-01-13"
```

See `Engaged.Callbacks` for all the functions implemented.

Often, when one has an email address in an expression, one would want to leave it as is.
Expressions accommodates this by having expressions that evaluate to nil left as is.

```elixir
iex(3)> Expression.evaluate_as_string!("info@support.com")
"info@support.com"
```

A thing to note though is that if `@support.com` does resolve to something with the given context,
it will still be applied:

```elixir
iex(6)> Expression.evaluate_as_string!("info@support.com", %{
...(6)>   "support" => %{
...(6)>     "com" => "example placeholder value"
...(6)>   }
...(6)> })
"infoexample placeholder value"
```

To properly escape the `@`, prefix it with another `@` as the example below:

```elixir
iex(4)> Expression.evaluate_as_string!("info@@support.com")
"info@support.com"
```

# Types

Expression knows the following types:

```elixir
iex> # Floats
iex> Expression.evaluate("@(1.23)")
{:ok, [1.23}
iex> # Integers
iex> Expression.evaluate("@(1)")
{:ok, [1]}
iex> # DateTime in ISO and a sloppy US formats
iex> Expression.evaluate("@(2020-12-13T23:35:55)")
{:ok, [~U[2020-12-13 23:35:55.0Z]]}
iex> Expression.evaluate("@(13-12-2020 23:35:55)")
{:ok, [~U[2020-12-13 23:35:55Z]]}
iex> # case insensitive booleans
iex> Expression.evaluate("@(true)")
{:ok, [true]}
iex> Expression.evaluate("@(TrUe)")
{:ok, [true]}
iex> Expression.evaluate("@(false)")
{:ok, [false]}
iex> Expression.evaluate("@(FaLsE)")
{:ok, [false]}
```

# Lazy roots

A variable does not have to be loaded into the context up front. Register its
name as a lazy root and any path that starts there is handed, whole, to a
resolver function at the moment an expression reads it:

```elixir
resolver = fn "global", path, _context ->
  # path is [attribute: "clinics", key: 2, attribute: "city"]
  MyApp.DataTables.lookup(path)
end

context = Expression.Context.build(%{"contact" => contact}, lazy: %{"global" => resolver})

Expression.evaluate_as_string!("Your clinic is in @global.clinics[2].city", context)
```

The resolver is called once per path and returns `{:ok, value}`,
`{:ok, value, remaining_segments}`, `:not_found` or `{:error, reason}`. Key
expressions such as `[contact.row]` are evaluated before the call. Root names
must be registered in lowercase, and nothing is cached between calls.

See the "Lazy roots" section of the `Expression.Context` documentation for the
full contract.

# Future extensions

- It may be worth implementing a binary only expression parser, something
  that is guaranteed to only return a `true` or `false`. That could be useful
  when building decision trees with dynamic conditionals depending on context.

## Installation

> This is not available in Hex.pm or Hexdocs.pm yet

If [available in Hex](https://hex.pm/docs/publish), the package can be installed
by adding `expression` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:expression, "~> 3.0.0-rc.7"}
  ]
end
```

## Doing releases

To publish a new release:

1. Update the version in `mix.exs` (`@version`) and in this README (the dependency example)
2. Merge the version bump to `develop` via a Pull Request
3. Go to the [GitHub Releases page](https://github.com/turnhub/expression/releases)
4. Click "Draft a new release"
5. Create a new tag matching the version (e.g., `2.48.0`)
6. Fill in the release notes and publish

The release workflow will verify that `mix.exs` and `README.md` versions match the release tag, then publish to Hex.pm. If versions don't match, the workflow will fail with an error message.

### Why Not Automate Release Version Updates in Code?

Our branch protection rules require all commits to have verified signatures and be made through pull requests. 
GitHub Actions workflows cannot satisfy these requirements.
This is intentional: it ensures all code changes, including version bumps, go through proper review.

## Documentation

Documentation can be generated with [ExDoc](https://github.com/elixir-lang/ex_doc)
and published on [HexDocs](https://hexdocs.pm). Once published, the docs can
be found at [https://hexdocs.pm/expression](https://hexdocs.pm/expression).

## Testing & Compatibility

We follow a diagonal testing strategy to ensure backward compatibility while keeping CI manageable. If you encounter issues with a specific version combination within our supported range, please open an issue.
