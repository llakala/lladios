let
  sortByOrder = builtins.sort (a: b: a.order < b.order);
  mapValues = map (mutation: mutation.value);
in
merge: definitions: merge (mapValues (sortByOrder definitions))
