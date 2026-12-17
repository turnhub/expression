defmodule Expression.LazyTest do
  use ExUnit.Case, async: true

  alias Expression.Context

  # Builds a context whose lazy roots report every call to the test process
  # before answering with `fun`, so tests can assert on arguments and counts.
  defp lazy_context(fun, opts \\ []) do
    test_pid = self()

    resolver = fn root, path, context ->
      send(test_pid, {:resolved, root, path})
      fun.(root, path, context)
    end

    roots = Keyword.get(opts, :roots, ["global"])

    Context.build(Keyword.get(opts, :vars, %{}), lazy: Map.new(roots, &{&1, resolver}))
  end

  defp resolver_calls do
    receive do
      {:resolved, root, path} -> [{root, path} | resolver_calls()]
    after
      0 -> []
    end
  end

  describe "path shapes" do
    test "the root alone arrives with an empty path" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "root"} end)

      assert Expression.evaluate!("@global", context) == "root"
      assert resolver_calls() == [{"global", []}]
    end

    test "a single attribute" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "value"} end)

      assert Expression.evaluate!("@global.foo", context) == "value"
      assert resolver_calls() == [{"global", [attribute: "foo"]}]
    end

    test "attributes around a key" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "value"} end)

      assert Expression.evaluate!("@global.foo.rows[0].city", context) == "value"

      assert resolver_calls() == [
               {"global", [attribute: "foo", attribute: "rows", key: 0, attribute: "city"]}
             ]
    end

    test "a path that ends in a key" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "value"} end)

      assert Expression.evaluate!("@global.foo[2].bar[2]", context) == "value"

      assert resolver_calls() == [
               {"global", [attribute: "foo", key: 2, attribute: "bar", key: 2]}
             ]
    end

    test "a literal in attribute position is a string key" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "value"} end)

      assert Expression.evaluate!("@global.foo.123.bar", context) == "value"

      assert resolver_calls() == [
               {"global", [attribute: "foo", attribute: "123", attribute: "bar"]}
             ]
    end

    test "a key directly on the root, itself a path, arrives evaluated" do
      context =
        lazy_context(fn _root, _path, _context -> {:ok, "value"} end,
          roots: ["foo"],
          vars: %{"contact" => %{"row" => 3}}
        )

      assert Expression.evaluate!("@foo[contact.row].bar", context) == "value"
      assert resolver_calls() == [{"foo", [key: 3, attribute: "bar"]}]
    end

    # This records current parser behaviour: the parser lowercases every
    # variable name, so the resolver sees lowercase segments. The library itself
    # applies no case rule, so when the parser stops lowercasing this test will
    # change to expect "Config" and "ClinicName".
    test "mixed-case input arrives lowercased" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "value"} end)

      assert Expression.evaluate!("@global.Config.ClinicName", context) == "value"
      assert resolver_calls() == [{"global", [attribute: "config", attribute: "clinicname"]}]
    end

    test "a path as a function argument" do
      context = lazy_context(fn _root, _path, _context -> {:ok, [1, 2, 3]} end)

      assert Expression.evaluate!("@count(global.foo.rows)", context) == 3
      assert resolver_calls() == [{"global", [attribute: "foo", attribute: "rows"]}]
    end
  end

  describe "keys" do
    test "a numeric key is truncated to an integer" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "value"} end)

      assert Expression.evaluate!("@global.foo[2.7]", context) == "value"
      assert resolver_calls() == [{"global", [attribute: "foo", key: 2]}]
    end

    test "a string key arrives as a string" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "value"} end)

      assert Expression.evaluate!(~s|@global.foo["x"].bar|, context) == "value"
      assert resolver_calls() == [{"global", [attribute: "foo", key: "x", attribute: "bar"]}]
    end

    test "a key that is a path into vars arrives evaluated" do
      context =
        lazy_context(fn _root, _path, _context -> {:ok, "value"} end,
          vars: %{"contact" => %{"row" => 4}}
        )

      assert Expression.evaluate!("@global.foo[contact.row].bar", context) == "value"
      assert resolver_calls() == [{"global", [attribute: "foo", key: 4, attribute: "bar"]}]
    end

    test "a key that is itself a lazy path resolves first" do
      context =
        lazy_context(fn
          "global", [attribute: "idx"], _context -> {:ok, 1}
          "global", _path, _context -> {:ok, "value"}
        end)

      assert Expression.evaluate!("@global.foo[global.idx].bar", context) == "value"

      assert resolver_calls() == [
               {"global", [attribute: "idx"]},
               {"global", [attribute: "foo", key: 1, attribute: "bar"]}
             ]
    end

    test "a lazy key on a path that is not lazy resolves" do
      context =
        lazy_context(fn _root, _path, _context -> {:ok, 1} end,
          vars: %{"rows" => [%{"city" => "Cape Town"}, %{"city" => "Durban"}]}
        )

      assert Expression.evaluate!("@rows[global.idx].city", context) == "Durban"
      assert resolver_calls() == [{"global", [attribute: "idx"]}]
    end

    test "a missing key variable gives nil without calling the resolver" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "value"} end)

      assert Expression.evaluate!("@global.foo[missing].bar", context) == nil
      assert Expression.evaluate!("@global.foo[contact.row].bar", context) == nil
      assert resolver_calls() == []
    end
  end

  describe "{:ok, value}" do
    test "returns scalars, maps and lists as they are" do
      values = %{
        "text" => "hello",
        "number" => 42,
        "flag" => false,
        "nothing" => nil,
        "map" => %{"City" => "Durban"},
        "list" => [1, "two", %{"three" => 3}]
      }

      context =
        lazy_context(fn "global", [attribute: name], _context ->
          {:ok, Map.fetch!(values, name)}
        end)

      for {name, value} <- values do
        assert Expression.evaluate!("@global.#{name}", context) == value
      end
    end

    test "consumes the whole path" do
      context = lazy_context(fn _root, _path, _context -> {:ok, %{"city" => "Durban"}} end)

      assert Expression.evaluate!("@global.clinic.city", context) == %{"city" => "Durban"}
    end
  end

  describe "{:ok, value, remaining}" do
    test "continues in memory for attributes and keys" do
      table = %{"Rows" => [%{"city" => "Cape Town"}, %{"city" => "Durban"}]}

      context =
        lazy_context(fn "global", [{:attribute, "clinics"} | remaining], _context ->
          {:ok, table, remaining}
        end)

      # `rows` matches `Rows` through the case-insensitive in-memory lookup
      assert Expression.evaluate!("@global.clinics.rows[1].city", context) == "Durban"
      assert Expression.evaluate!("@global.clinics.rows[5].city", context) == nil
      assert Expression.evaluate!(~s|@global.clinics["Rows"][0].city|, context) == "Cape Town"

      assert [{"global", [{:attribute, "clinics"} | _]}, _second, _third] = resolver_calls()
    end

    test "an attribute missing in memory renders the whole reference back" do
      context =
        lazy_context(fn "global", [{:attribute, "clinics"} | remaining], _context ->
          {:ok, %{"name" => "Clinics"}, remaining}
        end)

      assert Expression.evaluate!("@global.clinics.missing", context) == nil

      assert Expression.evaluate_as_string!("@global.clinics.missing", context) ==
               "@global.clinics.missing"
    end

    test "an empty remainder returns the value" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "value", []} end)

      assert Expression.evaluate!("@global.foo", context) == "value"
    end
  end

  describe ":not_found" do
    test "gives nil through evaluate! and renders back through evaluate_as_string!" do
      context = lazy_context(fn _root, _path, _context -> :not_found end)

      assert Expression.evaluate!("@global.foo.bar", context) == nil
      assert Expression.evaluate_as_string!("@global.foo.bar", context) == "@global.foo.bar"
      assert Expression.evaluate_as_string!("@global", context) == "@global"

      assert Expression.evaluate_as_string!("Hi @global.foo, bye", context) ==
               "Hi @global.foo, bye"
    end

    test "names the root followed by each segment as a string" do
      context = lazy_context(fn _root, _path, _context -> :not_found end)

      assert Expression.Eval.eval!(Expression.parse!("@global.foo[2].bar"), context) ==
               {:not_found, ["global", "foo", "2", "bar"]}
    end
  end

  describe "{:error, reason}" do
    test "raises an eval error that names the path and the reason" do
      context = lazy_context(fn _root, _path, _context -> {:error, :database_locked} end)

      error =
        assert_raise Expression.Error, fn ->
          Expression.evaluate!("@global.foo[2].bar", context)
        end

      assert %Expression.Error{type: :eval, message: message} = error
      assert message =~ "global.foo[2].bar"
      assert message =~ ":database_locked"

      assert {:error, %Expression.Error{type: :eval}} =
               Expression.evaluate("@global.foo", context)

      assert_raise Expression.Error, fn ->
        Expression.evaluate_as_string!("@global.foo", context)
      end
    end
  end

  describe "resolver exceptions" do
    test "propagate unchanged" do
      context = lazy_context(fn _root, _path, _context -> raise KeyError, key: :boom end)

      assert_raise KeyError, fn -> Expression.evaluate!("@global.foo", context) end
      assert_raise KeyError, fn -> Expression.evaluate_as_string!("@global.foo", context) end
    end

    test "an unexpected return value is an argument error" do
      context = lazy_context(fn _root, _path, _context -> "bare value" end)

      assert_raise ArgumentError, ~r/returned "bare value"/, fn ->
        Expression.evaluate_as_string!("@global.foo", context)
      end
    end
  end

  describe "call counts" do
    test "the resolver is called once per path, not once per step" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "Durban"} end)

      assert Expression.evaluate!("@global.foo.rows[0].city", context) == "Durban"
      assert [{"global", [_, _, _, _]}] = resolver_calls()
    end

    test "each path in an expression is resolved, without caching" do
      context = lazy_context(fn _root, _path, _context -> {:ok, 2} end)

      assert Expression.evaluate!("@(global.a + global.a)", context) == 4
      assert resolver_calls() == [{"global", [attribute: "a"]}, {"global", [attribute: "a"]}]
    end
  end

  describe "alongside the rest of the evaluator" do
    test "a lazy path inside a lambda body resolves" do
      context =
        lazy_context(fn "global", [attribute: "offset"], _context -> {:ok, 10} end,
          vars: %{"items" => [1, 2, 3]}
        )

      assert Expression.evaluate!("@(map(items, &(&1 + global.offset)))", context) == [11, 12, 13]
      assert length(resolver_calls()) == 3
    end

    test "a lambda capture path still reads in memory over a lazy list" do
      context =
        lazy_context(fn _root, _path, _context ->
          {:ok, [%{"city" => "Cape Town"}, %{"city" => "Durban"}]}
        end)

      assert Expression.evaluate!("@map(global.rows, &(&1.city))", context) ==
               ["Cape Town", "Durban"]

      assert resolver_calls() == [{"global", [attribute: "rows"]}]
    end

    test "a path rooted at a function result still reads in memory" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "value"} end)

      assert Expression.evaluate!(~s|@(split("a b", " ")[1])|, context) == "b"

      # Attribute access into a struct reads nothing, with or without lazy roots
      assert Expression.evaluate!("@(date(2022, 2, 3).month)", context) ==
               Expression.evaluate!("@(date(2022, 2, 3).month)", Context.build(%{}))

      assert resolver_calls() == []
    end

    test "a lazy root shadows a vars entry of the same name" do
      context =
        lazy_context(fn _root, _path, _context -> {:ok, "lazy"} end,
          vars: %{"global" => %{"foo" => "in memory"}}
        )

      assert Expression.evaluate!("@global.foo", context) == "lazy"
      assert Expression.evaluate!("@global", context) == "lazy"
    end

    test "other names in the same expression still read from vars" do
      context =
        lazy_context(fn _root, _path, _context -> {:ok, "Durban"} end,
          vars: %{"contact" => %{"Name" => "Jane"}, "rows" => [%{"n" => 1}, %{"n" => 2}]}
        )

      assert Expression.evaluate_as_string!("@contact.name is in @global.city", context) ==
               "Jane is in Durban"

      assert Expression.evaluate!("@rows[1].n", context) == 2
      assert Expression.evaluate!("@contact.missing", context) == nil
      assert Expression.evaluate_as_string!("@unknown.name", context) == "@unknown.name"
      assert resolver_calls() == [{"global", [attribute: "city"]}]
    end

    test "a lazy root is only a root: the same name deeper in a path reads from vars" do
      context =
        lazy_context(fn _root, _path, _context -> {:ok, "lazy"} end,
          vars: %{"contact" => %{"global" => "in memory"}}
        )

      assert Expression.evaluate!("@contact.global", context) == "in memory"
      assert resolver_calls() == []
    end

    test "a lazy path inside a template string resolves" do
      context = lazy_context(fn _root, _path, _context -> {:ok, "Jane"} end)

      assert Expression.evaluate_as_string!("Hello @global.config.name", context) == "Hello Jane"

      assert Expression.evaluate!(~s|@("Hello @global.config.name")|, context) == "Hello Jane"

      assert resolver_calls() == [
               {"global", [attribute: "config", attribute: "name"]},
               {"global", [attribute: "config", attribute: "name"]}
             ]
    end

    test "the resolver receives the full context" do
      test_pid = self()

      resolver = fn _root, _path, context ->
        send(test_pid, {:context, context})
        {:ok, "value"}
      end

      context =
        Context.build(%{"name" => "Jane"}, lazy: %{"global" => resolver}, private: %{id: 1})

      assert Expression.evaluate!("@global.foo", context) == "value"
      assert_received {:context, ^context}
    end
  end

  describe "contexts without lazy roots" do
    test "a plain-map context with a key named global is unaffected" do
      context = %{"global" => %{"foo" => %{"rows" => [%{"city" => "Durban"}]}}}

      assert Expression.evaluate!("@global.foo.rows[0].city", context) == "Durban"
      assert Expression.evaluate!("@global.missing", context) == nil
      assert Expression.evaluate_as_string!("@global.missing", context) == "@missing"
    end

    test "a struct context with an empty lazy map reads from vars" do
      context = Context.build(%{"global" => %{"foo" => %{"rows" => [%{"city" => "Durban"}]}}})

      assert context.lazy == %{}
      assert Expression.evaluate!("@global.foo.rows[0].city", context) == "Durban"
      assert Expression.evaluate!("@(map(global.foo.rows, &(&1.city)))", context) == ["Durban"]
    end
  end
end
