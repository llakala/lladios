/*
  A tiny & fast composable type system for Nix, in Nix.

  Named after the [little penguin](https://www.doc.govt.nz/nature/native-animals/birds/birds-a-z/penguins/little-penguin-korora/).

  # Features

  - Types
    - Primitive types (`string`, `int`, etc)
    - Polymorphic types (`union`, `attrsOf`, etc)
    - Struct types

  # Basic usage

  ## Checking (throws on error)

  Korora is primarily intended to wrap around some value with the `check`
  attribute:

  ```nix
  let
    t = types.string;
    value = 1;
  in
  t.check value
  ```

  On success, `check` returns the value that was passed in.
  On failure, it throws an error message.

  ## Inspecting (doesn't throw on error)

  For cases where it doesn't make sense to throw, the `inspect` attribute can be
  used to determine whether a typecheck passes:

  ```nix
  let
    t = types.string;
    value = 1;
    error = t.inspect value;
  in
  if error == null then
    # handle success case
  else
    # use the string error message however you wish
  ```

  On success, `inspect` returns null. On failure, it returns an error message as a string.

  ## Checking status and rationale separately

  For performance reasons, both `check` and `inspect` are implemented in terms
  of two separate internal functions - `verify` and `explain`.

  ```nix
  let
    t = types.string;
    value = 1;
  in
  if t.verify value then
    # handle success case
  else
    let
      error = t.explain value;
    in
    # use the error message however you wish
  ```

  `verify` returns true/false, which returns whether the typecheck passed.
  `explain` returns a string representing _why_ the typecheck failed. This
  function should only be called if `verify value == false`.

  This allows polymorphic types to be very fast, as they only need to call the
  `verify` functions of subtypes. `explain` is only called recursively if the
  top-level type fails.

  # Reference
*/
let
  inherit (builtins)
    all
    any
    attrNames
    attrValues
    concatStringsSep
    elem
    elemAt
    genList
    isAttrs
    isBool
    isFloat
    isFunction
    isInt
    isList
    isPath
    isString
    length
    mapAttrs
    partition
    seq
    trace
    ;
  warn = builtins.warn or trace;

  joinKeys = list: concatStringsSep ", " (map (e: "'${e}'") list);

  toPretty = import ./toPretty.nix { indent = "    "; };

  notOfType =
    # name of the expected type
    name:
    # value that failed the type check
    v:
    "value '${toPretty v}' is not of type '${name}'";

  fix =
    f:
    let
      x = f x;
    in
    x;

  # Find the first element in a list that fails to verify with the given type.
  # Assumes that the list has already been checked with `all`, and at least one
  # element failed the typecheck
  explainFirstFailingValue =
    # returns true/false depending on whether typecheck passed
    verify:
    # generates a custom error message for when the verify function failed
    explain:
    # list where at least one value failed the typecheck
    list:
    let
      recurse =
        i:
        let
          v = elemAt list i;
        in
        if verify v then recurse (i + 1) else explain v;
    in
    recurse 0;

  # Find the first element in the list where the given function returns a string
  # (representing an error).
  # If the validate function passes for all elements, returns null
  validateAll =
    # returns null/string depending on whether typecheck passed
    validate:
    # list of elemenets to attempt validation on
    list:
    let
      len = length list;
      recurse =
        i:
        let
          result = validate (elemAt list i);
        in
        if i == len then
          null
        else if result == null then
          recurse (i + 1)
        else
          result;
    in
    recurse 0;

  # Find the first function that fails on the given value.
  explainFirstFailingFunction =
    # each element returns true/false
    verifiers:
    # each element contains a custom error message
    explanations:
    # the value to be checked
    v:
    let
      recurse = i: if (elemAt verifiers i) v then recurse (i + 1) else elemAt explanations i;
    in
    recurse 0;

  typedefMessage = trace ''
    At least one of your Adios modules used `types.typedef` or `types.typedef'`.
    These functions have been deprecated in favor of `types.new`.

    See the lladios changelog for rationale and a migration guide:
    https://github.com/llakala/lladios/blob/main/CHANGELOG.md#new-typedef-function'' null;
  nullMessage = trace ''
    At least one of your Adios typechecks returned null.
    On success, typechecks should now return a string.

    See the lladios changelog for rationale and a migration guide:
    https://github.com/llakala/lladios/blob/main/CHANGELOG.md#new-typedef-function'' null;
in
fix (self: {

  /**
    Declare a custom type.
  */
  new =
    {
      # Name of the type as a string
      name,
      # Verification function.
      # Returns true/false representing a success/failure.
      verify,
      # Function to generate an error message when the verify function fails.
      explain ? notOfType name,
    }:
    {
      inherit name verify explain;
      inspect = v: if verify v then null else explain v;
      check =
        v:
        if verify v == true then
          v
        else if verify v == null then
          seq nullMessage v
        else
          throw (explain v);
    };

  # Undocumented - remove.
  typedef =
    # Name of the type as a string
    name:
    # Basic verification function returning a bool.
    verify:
    seq typedefMessage self.new {
      inherit name verify;
    };

  # Undocumented - remove.
  typedef' =
    # Name of the type as a string
    name:
    # Verification function returning null on success & a string with error message on error.
    verify:
    seq typedefMessage self.new {
      inherit name;
      verify =
        v:
        let
          result = verify v;
        in
        if result == true then true else false;
      explain = verify;
    };

  # Undocumented. Maybe remove this in favor of `notOfType`
  typeError = v: "value '${toPretty v}' failed the type check";

  /**
    Returns a "pretty" string representation of a value.

    Like `lib.generators.toPretty`, but with some custom features. Used
    internally, but also useful in documentation generation.

    # Arguments

    `options`
    - `allowPrettyValues`
      : If this is true, attrsets like { __pretty = fn; val = …; }
        will use `fn` to convert `val` to a pretty printed representation.
        (This means fn is type Value -> String.) False by default.
    - `multiline`
      : If this is true, the output is indented with newlines for attribute sets
        and lists. True by default.
    - `recursivelyMultiline`
      : If this is true, subattributes and sublists will be split onto multiple
      lines as well. True by default. Only has effect if `multiline` is true.
    - `indent`
      : Initial indentation. Defaults to the empty string.

    `value`
    : The value to be pretty-printed
  */
  toPretty = import ./toPretty.nix;

  /**
    Accepts a string.
  */
  string = self.new {
    name = "string";
    verify = isString;
  };

  /**
    Accepts any value - always passes.
  */
  any = self.new {
    name = "any";
    verify = _: true;
  };

  /**
    Accepts no values - always fails.
  */
  never = self.new {
    name = "never";
    verify = _: false;
  };

  /**
    Accepts an integer.
  */
  int = self.new {
    name = "int";
    verify = isInt;
  };

  /**
    Accepts a float.
  */
  float = self.new {
    name = "float";
    verify = isFloat;
  };

  /**
    Accepts either an int or a float.
  */
  number = self.new {
    name = "number";
    verify = v: isInt v || isFloat v;
  };

  /**
    Accepts a boolean.
  */
  bool = self.new {
    name = "bool";
    verify = isBool;
  };

  /**
    Accepts the value `null`.
  */
  null = self.new {
    name = "null";
    verify = isNull;
  };

  /**
    Accepts an attribute set.
  */
  attrs = self.new {
    name = "attrs";
    verify = isAttrs;
  };

  /**
    Accepts a list.
  */
  list = self.new {
    name = "list";
    verify = isList;
  };

  /**
    Accepts a function.
  */
  function = self.new {
    name = "function";
    verify = isFunction;
  };

  /**
    Accepts a path.
  */
  path = self.new {
    name = "path";
    verify = isPath;
  };

  /**
    Accepts a value that may technically not be a path, but has path-like
    properties.

    # Examples

    ```nix
    types.pathLike.verify ./foo
    -> true
    types.pathLike.verify pkgs.git
    -> true
    types.pathLike.verify "some-string"
    -> true
    ```
  */
  pathLike = self.new {
    name = "pathLike";
    verify = v: isPath v || v.type or null == "derivation" || isString v;
  };

  /**
    Accepts a derivation.

    # Example

    ```nix
    types.derivation.verify pkgs.hello
    -> true
  */
  derivation = self.new {
    name = "derivation";
    verify = v: v.type or null == "derivation";
  };

  /**
    Accepts any Korora type.

    # Example

    ```nix
    types.type.verify types.bool
    -> true
    ```
  */
  type = self.new {
    name = "type";
    verify = v: v ? name && isString v.name && v ? verify && isFunction v.verify;
  };

  optional = warn "Adios type 'optional<t>' has been renamed to 'nullOr<t>'" self.nullOr;

  /**
    Accepts either `null`, or values accepted by `<t>`.

    # Arguments

    `t`
    : The type to check non-null values.

    # Example

    ```nix
    (types.nullOr types.int).verify 7
    -> true
    ```
  */
  nullOr =
    t:
    let
      verify = t.verify;
    in
    self.new {
      name = "nullOr<${t.name}>";
      verify = v: v == null || verify v;
    };

  /**
    Accepts a list where all elements are of type `<t>`.

    # Arguments

    `t`
    : The type to check each element.

    # Examples

    ```nix
    (types.listOf types.string).verify [ "example" ]
    -> true
    (types.listOf types.bool).verify []
    -> true
    ```
  */
  listOf =
    t:
    let
      name = "listOf<${t.name}>";
      verifyAll = all t.verify;
    in
    self.new {
      inherit name;
      verify = list: isList list && verifyAll list;
      explain =
        list:
        "in type '${name}': "
        + (
          if !isList list then
            notOfType "list" list
          else
            "in element: ${explainFirstFailingValue t.verify t.explain list}"
        );
    };

  /**
    Accepts an attrset where all values are of type `<t>`.

    # Arguments

    `t`
    : The type to check each attribute.

    # Examples

    ```nix
    (types.attrsOf types.int).verify { a = 2; }
    -> true
    (types.attrsOf types.path).verify {}
    -> true
    ```
  */
  attrsOf =
    t:
    let
      name = "attrsOf<${t.name}>";
      verifyAll = all t.verify;
    in
    self.new {
      inherit name;
      verify = attrs: isAttrs attrs && verifyAll (attrValues attrs);
      explain =
        attrs:
        "in type '${name}': "
        + (
          if !isAttrs attrs then
            notOfType "attrs" attrs
          else
            explainFirstFailingValue (key: t.verify attrs.${key}) (
              key: "in attribute '${key}': ${t.explain attrs.${key}}"
            ) (attrNames attrs)
        );
    };

  /**
    Accepts if _any_ of the given types pass.

    # Arguments

    `types`
    : A list of types that can be accepted.

    # Examples

    ```nix
    let
      type = types.union [ types.int types.string types.bool ];
    in
    type.verify 1
    -> true
    type.verify "demo"
    -> true
    type.verify false
    -> true
    ```
  */
  union =
    types:
    assert isList types;
    let
      verifiers = map (t: t.verify) types;
    in
    self.new {
      name = "union<${concatStringsSep "," (map (t: t.name) types)}>";
      verify = v: any (verifier: verifier v) verifiers;
      # TODO: custom error message
    };

  /**
    Accepts only if either of the given types pass.
    Like `types.union`, but slightly faster and more convenient.

    # Arguments

    `t1`
    : The first type that can be accepted.

    `t2`
    : The second type that can be accepted. Only runs if `t1` fails.

    # Examples

    ```nix
    let
      type = types.either types.attrs types.null;
    in
    type.verify {}
    -> true
    type.verify null
    -> true
    ```
  */
  either =
    t1: t2:
    let
      verify1 = t1.verify;
      verify2 = t2.verify;
    in
    self.new {
      name = "either<${t1.name},${t2.name}>";
      verify = v: verify1 v || verify2 v;
    };

  /**
    Accepts a value only if _all_ of the given types pass.

    # Arguments

    `types`
    : A list of types that must all be accepted.
  */
  intersection =
    types:
    assert isList types;
    let
      verifiers = map (t: t.verify) types;
    in
    self.new {
      name = "intersection<${concatStringsSep "," (map (t: t.name) types)}>";
      verify = v: all (verifier: verifier v) verifiers;
      # TODO: custom explain message
    };

  /**
    Accepts only if both of the given types pass.
    Like `types.intersection`, but slightly faster and more convenient.

    # Arguments

    `t1`
    : The first type that must be accepted.

    `t2`
    : The second type that must be accepted.
  */
  both =
    t1: t2:
    let
      verify1 = t1.verify;
      verify2 = t2.verify;
    in
    self.new {
      name = "both<${t1.name},${t2.name}>";
      verify = v: verify1 v && verify2 v;
    };

  /**
    Renames an existing type.

    Because some polymorphic types (such as `types.attrsOf`) inherit names from
    their subtypes, the name must be changed to prevent a cycle.

    # Arguments

    `name`
    : The new name of the type.

    `type`
    : The type to be renamed.

    # Example

    ```nix
    types.attrsOf (
      types.rename "eitherType" (types.union [
        types.string
        myType
      ])
    );
    ```
  */
  rename =
    name: type:
    # TODO: properly handle optionalAttr
    self.new {
      inherit name;
      inherit (type) verify explain;
    };

  /**
    Accepts an attribute set where only specific attributes are allowed.

    # Arguments

    `name`
    : The name of the struct.

    `types`
    : An attribute set of types, where each attribute name maps to the type that
      should be used to check it.

    # Example

    ```nix
    types.struct "myStruct" {
      foo = types.string;
      bar = types.int;
      baz = types.optionalAttr types.bool;
    }
    ```

    # Features

    ## Totality

    By default, all attribute names must be present in a struct (modulo
    `optionalAttr`). It is possible to override this by specifying _totality_.

    ```nix
    (types.struct "myStruct" {
      foo = types.string;
    }).override { total = false; }
    ```

    This means that a `myStruct` struct can have any of the keys omitted. Thus these are valid:
    ```nix
    let
      s1 = { };
      s2 = { foo = "bar"; }
    in ...
    ```

    ## Unknown attribute names

    By default, unknown attribute names are not allowed.

    It is possible to override this by specifying `unknown` on struct creation:
    ```nix
    (types.struct "myStruct" {
      foo = types.string;
    }).override { unknown = true; }
    ```

    This means that
    ```nix
    {
      foo = "bar";
      baz = "hello";
    }
    ```
    is normally invalid, but works when `unknown` is set to `true`.

    Because Nix lacks primitive operations to iterate over attribute sets dynamically without
    allocation this function allocates one intermediate attribute set per struct verification.

    ## Custom invariants

    Custom struct verification functions can be added as such:
    ```nix
    (types.struct "testStruct2" {
      x = types.int;
      y = types.int;
    }).override {
      verify = v: if v.x + v.y == 2 then "VERBOTEN" else null;
    };
    ```

    ## Tips

    Setting `total = false` is equivalent to using `optionalAttr` for every
    type. However, the algorithm that's used is different.

    - If `total = true` (the default), structs iterate through every member,
    including optional members. If a member wasn't specified, but was optional,
    they simply skip the current iteration.

    - If `total = false`, structs instead iterate through every attribute that's
    actually specified. This improves performance when most of the attributes
    are specified rarely.

    If your struct requires some attributes to be specified, but most optional
    attributes are never set, it may be worth it to set `total = false`,
    and check for the required elements yourself in a custom `verify` function.

    For example:

    ```nix
    (types.struct "testStruct3" {
      requiredAttribute = types.int;
      optionalA = types.int;
      optionalB = types.string;
      optionalC = types.functoin;
    }).override {
      total = false;
      verify = v: v ? requiredAttribute;
    }
    ```
  */
  struct =
    let
      verifyTotalStruct =
        types: unknown: verify:
        let
          names = attrNames types;
          partioned = partition (name: types.${name}.__optional or false) names;
          verifiers =
            (
              if unknown then
                [ ]
              else if partioned.right == [ ] then
                [ (v: attrNames v == names) ]
              else
                [ (v: removeAttrs v names == { }) ]
            )
            ++ map (
              name:
              let
                verify = types.${name}.verify;
              in
              # optional types don't have to be specified
              v: !v ? ${name} || verify v.${name}
            ) partioned.right
            ++ map (
              if !unknown && partioned.right == [ ] then
                # In the common case, the initial condition also ensures that
                # all known attributes are specified, so rechecking with ? isn't
                # necessary
                name:
                let
                  verify = types.${name}.verify;
                in
                v: verify v.${name}
              else
                name:
                let
                  verify = types.${name}.verify;
                in
                v: v ? ${name} && verify v.${name}
            ) partioned.wrong
            ++ (if verify == null then [ ] else [ verify ]);
        in
        v: isAttrs v && all (verifier: verifier v) verifiers;
      verifyNonTotalStruct =
        types: unknown: verify:
        let
          noCustomVerify = verify == null;
          verifiers = mapAttrs (_: type: type.verify) types;
        in
        if unknown then
          v:
          isAttrs v
          # if attribute is a member, it passes
          && all (name: !verifiers ? ${name} || verifiers.${name} v.${name}) (attrNames v)
          # custom verifier passes
          && (noCustomVerify || verify v)
        else
          v:
          isAttrs v
          # all attributes are members and pass
          && all (name: verifiers.${name} or (_: false) v.${name}) (attrNames v)
          # custom verifier passes
          && (noCustomVerify || verify v);
    in
    name: types:
    let
      mkStruct =
        {
          total ? true,
          unknown ? false,
          verify ? null,
          explain ? null,
        }:
        self.new {
          name = "struct<${name}>";
          verify = (if total then verifyTotalStruct else verifyNonTotalStruct) types unknown verify;
          explain =
            v:
            let
              names = attrNames types;
              explanation = validateAll (
                name:
                if !v ? ${name} then
                  if !total || (types.${name}.__optional or false) then null else "missing member '${name}'"
                else if !types.${name}.verify v.${name} then
                  "in member '${name}': ${types.${name}.explain v.${name}}"
                else
                  null
              ) names;
            in
            "in struct '${name}': "
            + (
              if !isAttrs v then
                notOfType "attrs" v
              else if explanation != null then
                explanation
              else if !unknown && (removeAttrs v names != { }) then
                "keys [${joinKeys (attrNames (removeAttrs v names))}] are unrecognized, expected keys are [${joinKeys names}]"
              else if explain == null then
                "failed to match custom verification function"
              else
                explain v
            );
        }
        // {
          override = mkStruct;
        };
    in
    mkStruct { };

  /**
    Marks a type as "optional" inside a struct. If an optional attribute isn't
    included, the struct will still pass.

    # Arguments

    `t`
    : The type that should be checked if the attribute is present.

    # Example

    ```nix
    let
      demoStruct = types.struct {
        foo = types.int;
        bar = types.optionalAttr types.string;
      };
    in
    demoStruct.verify { foo = 2; }
    -> true
    ```
  */
  optionalAttr =
    t:
    self.new {
      name = "optionalAttr<${t.name}>";
      verify = t.verify;
    }
    // {
      __optional = true;
      # propagate original error, optionalAttr is implementation detail
      explain = t.explain;
    };

  /**
    Accepts any of the given values.

    # Arguments

    `values`
    : A list of values that are accepted. Unrestricted in type - any value is allowed.

    # Examples

    ```nix
    (types.enum [ "foo" "bar" ]).verify "bar"
    -> true

    (types.enum [
      "foo"
      {}
      null
      [ 5 ]
    ]).verify null
    -> true
    ```
  */
  enum =
    name: elems:
    assert isList elems;
    self.new {
      inherit name;
      verify = v: elem v elems;
      explain = v: "in type '${name}': '${toPretty v}' is not a member of the enum";
    };

  /**
    Accepts a list where each element matches the type at that index.

    # Arguments

    `types`
    : A list of types, where the type at index `i` will verify the list element at index `i`.

    # Example

    ```nix
    (types.tuple [ types.int types.bool ]).verify [ 1 false ]
    -> true
    ```
  */
  tuple =
    types:
    assert isList types;
    let
      name = "tuple<${concatStringsSep "," (map (t: t.name) types)}>";
      len = length types;
      verifiers = genList (
        i:
        let
          verify = (elemAt types i).verify;
        in
        v: verify (elemAt v i)
      ) len;
    in
    self.new {
      inherit name;
      verify = v: isList v && length v == len && all (verifier: verifier v) verifiers;
      explain =
        tuple:
        if !isList tuple then
          "in type '${name}': " + notOfType "list" tuple
        else if length tuple != len then
          "in type '${name}': expected tuple of length ${toString len} but value '${toPretty tuple}' has length ${toString (length tuple)}"
        else
          let
            explainers = genList (
              i:
              let
                type = elemAt types i;
                tupleElem = elemAt tuple i;
              in
              "in element ${toString i} of type '${name}': ${type.explain tupleElem}"
            ) len;
          in
          explainFirstFailingFunction verifiers explainers tuple;
    };

  # Undocumented - this isn't actually a type, and we can write a better version
  # when apply semantics are added.
  defun =
    name: paramTypes: resultType:
    let
      verifyFuncs = map (type: type.verify) paramTypes;
      len = length paramTypes;
      recurse =
        i: acc:
        if i != len then
          # more parameters need to be passed to the function
          let
            verify = elemAt verifyFuncs i;
          in
          value:
          if verify value then
            recurse (i + 1) (acc value)
          else
            let
              type = elemAt paramTypes i;
            in
            throw "in argument ${toString i}: ${type.explain value}"
        else
        # all parameters have been passed, check return value
        if resultType.verify acc then
          acc
        else
          throw "in return type: ${resultType.explain acc}";
    in
    recurse 0;
})
