defmodule Expression.V2.CallbacksTest do
  use ExUnit.Case, async: true
  doctest Expression.V2.Callbacks, import: true
  doctest Expression.V2.Callbacks.Standard, import: true

  alias Expression.V2
  alias Expression.V2.Callbacks

  defmodule CustomCallbacks do
    use Expression.V2.Callbacks

    def custom_exact(_ctx, value), do: {:exact, value}
    def custom_many_vargs(_ctx, values), do: {:vargs, values}
  end

  describe "unknown function names" do
    # The names are built at runtime, a literal would be able to end up in the
    # atom table through the compiled test module.
    defp unknown_function_name, do: "unknown_#{System.unique_integer([:positive])}"

    defp refute_atoms_created(name) do
      assert_raise ArgumentError, fn -> String.to_existing_atom(name) end
      assert_raise ArgumentError, fn -> String.to_existing_atom("#{name}_vargs") end
    end

    test "do not create atoms with eval/2" do
      name = unknown_function_name()
      assert ["#{name} is not implemented."] == V2.eval("@#{name}(1)")
      refute_atoms_created(name)
    end

    test "do not create atoms with eval_block/2" do
      name = unknown_function_name()
      assert "#{name} is not implemented." == V2.eval_block("#{name}(1)")
      refute_atoms_created(name)
    end

    test "do not create atoms with eval_as_string/2" do
      name = unknown_function_name()
      assert "#{name} is not implemented." == V2.eval_as_string("@#{name}(1)")
      refute_atoms_created(name)
    end

    test "do not create atoms inside a lambda" do
      name = unknown_function_name()
      assert [["#{name} is not implemented."]] == V2.eval("@map([1], &#{name}(&1))")
      refute_atoms_created(name)
    end

    test "do not create atoms with a custom callback module" do
      name = unknown_function_name()
      context = V2.Context.new(%{}, CustomCallbacks)
      assert ["#{name} is not implemented."] == V2.eval("@#{name}(1)", context)
      refute_atoms_created(name)
    end

    test "longer than the atom length limit are reported as not implemented" do
      name = String.duplicate("a", 300)
      assert ["#{name} is not implemented."] == V2.eval("@#{name}(1)")
    end
  end

  describe "implements/3" do
    test "resolves functions in the callback module and falls back to the standard ones" do
      assert {:exact, CustomCallbacks, :custom_exact} =
               Callbacks.implements(CustomCallbacks, "custom_exact", [1])

      assert {:vargs, CustomCallbacks, :custom_many_vargs} =
               Callbacks.implements(CustomCallbacks, "custom_many", [1, 2, 3])

      assert {:exact, Callbacks.Standard, :upper} =
               Callbacks.implements(CustomCallbacks, "upper", ["a"])

      assert {:vargs, Callbacks.Standard, :and_vargs} =
               Callbacks.implements(CustomCallbacks, "and", [true, false])
    end
  end
end
