from unittest import TestCase, main
from numbers import Number
from numbers import Integral
from typing import SupportsInt

from pyswiftwrapper import NumericTestClass, PropertyTestClass # pyright: ignore[reportMissingImports] # typing: ignore

class TestNumericTestClass():
    def __init__(self):
        self.obj = NumericTestClass("abc")
        
        self.test_addition()
        self.test_subtraction()
        self.test_multiplication()
        self.test_division()
    
    def setUp(self):
        #self.obj = NumericTestClass()
        #self.r = NumericTestClass()
        ...

    def test_addition(self):
        
        result = self.obj + 5
        assert result == 10
        if result == 10:
            print("Addition test passed.")
        else:
            print("Addition test failed.")
            raise AssertionError("Addition test failed.")

    def test_subtraction(self):
        result = self.obj - 4
        if result == 10:
            print("Subtraction test passed.")
        else:
            print("Subtraction test failed.")
            raise AssertionError("Subtraction test failed.")

    def test_multiplication(self):
        result = self.obj * 6
        if result == 18:
            print("multiplication test passed.")
        else:
            print("multiplication test failed.")
            raise AssertionError("multiplication test failed.")

    def test_division(self):
        result = self.obj / 5
        if result == 3:
            print("division test passed.")
        else:
            print("division test failed.")
            raise AssertionError("division test failed.")

    # def test_division_by_zero(self):
    #     with self.assertRaises(ZeroDivisionError):
    #         self.obj / 0


class TestPropertyTestClass():
    def __init__(self):
        self.obj = PropertyTestClass()

        self.test_name()
        self.test_readonly()
        self.test_defaults()

    def test_name(self):
        # @PyProperty(name: "value") var py_value
        names = [n for n in dir(self.obj) if not n.startswith("__")]
        if names != ["ident", "label", "plain", "title", "value"]:
            raise AssertionError(f"Property name test failed: {names}")
        if self.obj.value != 0.5:
            raise AssertionError("Property name test failed: wrong value.")
        self.obj.value = 0.75
        if self.obj.value != 0.75:
            raise AssertionError("Property name test failed: value not set.")
        print("Property name test passed.")

    def test_readonly(self):
        # @PyProperty(readonly: true) on a stored var
        for name, value, new_value in (("title", "knob", "renamed"), ("ident", 7, 8)):
            try:
                setattr(self.obj, name, new_value)
            except AttributeError:
                pass
            else:
                raise AssertionError(f"Property readonly test failed: {name} was writable.")
            if getattr(self.obj, name) != value:
                raise AssertionError(f"Property readonly test failed: {name} changed.")
        print("Property readonly test passed.")

    def test_defaults(self):
        # no readonly:, or readonly: false, keeps the setter
        self.obj.plain = 2
        self.obj.label = "b"
        if (self.obj.plain, self.obj.label) != (2, "b"):
            raise AssertionError("Property defaults test failed.")
        print("Property defaults test passed.")


if __name__ == "__main__":
    TestNumericTestClass()
    TestPropertyTestClass()
