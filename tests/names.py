"""names.py REPORTS: the names of targets have to survive edits, as tools store what they find under them."""

import sys

sys.path.insert(0, sys.argv[1])
from target_names import names, test_name

SOURCE = '''let helper = 1

let%test_unit "parse" =
  Quickcheck.test
let%expect_test _ =
  ()
let%quick_test prop_x (x : int) =
let%test_unit ("a \\"quoted\\" one" [@tags "x"]) =
'''

found = [test_name(SOURCE, line) for line in (1, 3, 4, 5, 7, 8)]
assert found == [None, "parse", "parse", None, "prop_x", 'a \\"quoted\\" one'], found

before = names([("d/a.ml:12", "x"), ("d/a.ml:30", "y")])
assert before == names([("d/a.ml:112", "x"), ("d/a.ml:130", "y")]) == ["d/a.ml/x", "d/a.ml/y"], before
# Equal ones are numbered by their place, whatever the order of the list.
assert names([("a.ml:12#2", "x"), ("a.ml:12", "x")]) == ["a.ml/x~2", "a.ml/x"]
assert names([("a.ml:9#10", None), ("a.ml:9#2", None)]) == ["a.ml/unnamed~2", "a.ml/unnamed"]
