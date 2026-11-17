/*
  A tiny & fast composable type system for Nix, in Nix.

  Named after the [little penguin](https://www.doc.govt.nz/nature/native-animals/birds/birds-a-z/penguins/little-penguin-korora/).

  # Features

  - Types
    - Primitive types (`string`, `int`, etc)
    - Polymorphic types (`union`, `attrsOf`, etc)
    - Struct types
    - Lazy types (`lazy.attrsOf`, etc)
    - Unsafe types (`either` with lazy types, etc)

  # Usage

  ## Defining types

  Korora exposes a set of basic types and several polymorphic types. This API
  should be powerful enough for most purposes.

  ```nix
  {
    t1 = types.int;
    t2 = types.attrsOf types.int;
    t3 = types.either (types.attrsOf types.int) (types.listOf types.bool);
    t4 = types.struct "someStructName" {
      a = types.path;
      b = types.optionalAttr types.bool;
      c = types.listOf (types.nullOr types.string);
    };
    t5 = types.enum "someEnumName" [
      "a"
      null
      28
      [ 1 8 15 ]
    ];
  }
  ```

  See also the documentation on `types.new` for declaring custom types.

  # Calling types yourself

  Korora is primarily intended for usage within Adios, where typechecks are
  automatically run for module options. However, Korora can be used in other
  contexts as a generic typing library for Nix. To do this, one should be
  familar with the API exposed by a type.

  ## Checking a value (throws on error)

  Korora types expose a `check` function. This is the attribute used by Adios,
  and is likely to fit most usecases.

  ```nix
  let
    t = types.string;
    value = 1;
  in
  t.check value
  ```

  On success, `check` returns the input value `v`. If the type had apply
  semantics, it instead returns the result of `apply v`.

  On failure, `check` throws an error message, using the type's `explain`
  function if it was defined.

  ## Inspecting (doesn't throw on error)

  For cases where it doesn't make sense to throw (such as testing), the
  `inspect` attribute can be used to determine whether a typecheck passes. This
  is currently an implementation detail for testing Korora, and it may change in
  the future.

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

  ## Other attributes

  Types also expose the attributes used to define them - `name`, `verify`, `explain`,
  and `apply`. These are useful when creating a custom polymorphic type. See the
  `types.new` documentation for examples of using these attrbutes.

  # Reference
*/
let
  inherit (builtins)
    all
    any
    attrNames
    attrValues
    catAttrs
    concatStringsSep
    deepSeq
    elem
    elemAt
    filter
    foldl'
    genList
    head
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

  concatCommas = concatStringsSep ", ";
  getNames = catAttrs "name";
  joinKeys = list: concatCommas (map (e: "'${e}'") list);
  joinTypes = list: concatCommas (getNames list);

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

  nullMessage = trace ''
    At least one of your Adios typechecks returned null.
    On success, typechecks should now return a string.

    See the lladios changelog for rationale and a migration guide:
    https://github.com/llakala/lladios/blob/main/CHANGELOG.md#new-typedef-function'' null;
  renameMessage = trace ''
    At least one of your Adios types used 'types.rename'.
    This is deprecated in favor of <type>.override.

    See the lladios changelog for more info:
    https://github.com/llakala/lladios/blob/main/CHANGELOG.md#rename-deprecated'' null;
  noApplyMessage = trace ''
    At least one of your Adios types (defined via `types.new` didn't specify an `apply` attribute.
    'apply' allows types to return a new value upon passing. For types without apply semantics, it should be set to null.

    See the lladios changelog for more info:
    https://github.com/llakala/lladios/blob/main/CHANGELOG.md#apply-semantics'' null;
in
fix (self: {

  /**
    Declare a custom type.

    ## Examples

    ```nix
    {
      t1 = types.new {
        name = "positiveInteger";
        # verify is called with some value, and returns whether the typecheck
        # passed
        verify = v: isInt v && v >= 0;
        apply = null; # return the input value upon passing
      };
      t2 = types.new {
        name = "nonEmptyString";
        verify = v: isString v && length v != 0;
        apply = null;
        # return a custom error message when the typecheck fails
        explain =
          v:
          if !isString v then
            "value was a(n) ${typeOf v} instead of a string"
          else
            "value was an empty string";
      };
      t3 = types.new {
        name = "intMerger";
        verify = v: isList v && all isInt v;
        # return the integers summed together when v passes `verify`
        apply = v: foldl' (acc: v: acc + v) 0 list;
      };
      # polymorphic type
      t4 =
        t:
        let
          name = "singleton<${t.name}>";
          # for performance, only lookup the attributes once
          inherit (t) verify apply explain;
        in
        types.new {
          inherit name;
          verify = list: isList list && length list == 1 && verify (head list);
          # propagate the subtype's apply function if it's defined. if not, set
          # `apply = null` to prevent any overhead.
          apply = if apply == null then null else v: apply (head v);
          explain =
            v:
            if !isList v then
              "in type '${name}': value was expected to be a list, but was a(n) '${typeOf v}'"
            else if length v != 1 then
              "in type '${name}': list was of length '${length v}', but was expected to be of length 1"
            else
              "in type '${name}': in element: '${explain (head v)}'";
        };
    }
    ```

    ## Overriding types

    Recursive types can trigger infinite recursion for two reasons:

    1. The name of the type recursed into itself
    2. The subtypes were checked for apply semantics, which recursed back into the type itself

    To fix these cycles, `<type>.override` can be used:

    ```nix
    let
      recursiveType = types.attrsOf (
        types.either types.string (
          recursiveType.override {
            name = "self";
            apply = null;
          }
        )
      );
    in
    recursiveType.check {
      a = "demo";
      b.c = "strings";
    }
    ```

    If a type _does_ have apply semantics, simply setting `apply` to a function will prevent the infinite recursion.

    ```nix
    let
      recursiveType = types.struct "recursive" {
        signed = types.new {
          name = "signer"; # signs the attrset as checked
          verify = builtins.isAttrs;
          apply = v: v // { checked = true; };
        };
        self = types.optionalAttr (
          recursiveType.override {
            # no need to override name here
            apply = v: recursiveType.apply v;
          }
        );
      };
    in
    recursiveType.check {
      signed = {};
      self.signed = {};
    }
    ```
  */
  new =
    {
      # Name of the type as a string
      name,
      # Verification function.
      # Returns true/false representing a success/failure.
      verify ? null,
      # Verification function which propagates verification strictness to nested types.
      # Takes the name of the verification function (useful with the type.${verifyVariant} syntax)
      # to call on subtypes and returns a `verify` function.
      verifyNested ? null,
      # Function to "apply" the type when it passes. Only necessary when a type
      # has apply semantics. For basic types, set this to null.
      apply ? seq noApplyMessage (warn "no 'apply' attribute in type '${name}'" null),
      # Function to generate an error message when the verify function fails.
      explain ? notOfType name,
    }@params:
    let
      verifyNull = verify == null;
      verifyNestedNull = verifyNested == null;

      # Prefer simple verify if provided.
      lazyVerify = if !verifyNull then verify else verifyNested "verify";
      # Prefer propagated verify if provided.
      strictVerify =
        if
          # HACK: Making sure everything is set up correctly.
          # (
          #   if verifyNestedNull then
          #     warn "${name} is not a composite type (or does not verify its contained values)" (!verifyNestedNull)
          #   else
          (!verifyNestedNull)
        # )
        then
          verifyNested "strictVerify"
        else
          verify;
    in
    assert
      !(verifyNull && verifyNestedNull)
      || warn "the type '${name}' did not supply a verify or verifyNested function." false;
    {
      inherit
        name
        explain
        apply
        strictVerify
        ;
      verify = lazyVerify;

      inspect =
        if apply == null then
          v: if strictVerify v then null else explain v
        else
          v: if strictVerify v then deepSeq (apply v) null else explain v;
      # HACK: For testing lazy types, now that inspect matches check in throw-behaviour.
      lazyInspect =
        if apply == null then
          v: if lazyVerify v then null else explain v
        else
          v: if lazyVerify v then seq (apply v) null else explain v;
      override = newParams: self.new (params // newParams);
      check =
        if apply == null then
          v:
          if strictVerify v then
            v
          else if strictVerify v == null then
            seq nullMessage v
          else
            throw (explain v)
        else
          v:
          if strictVerify v then
            apply v
          else if strictVerify v == null then
            seq nullMessage v
          else
            throw (explain v);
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
    apply = null;
  };

  /**
    Accepts any value - always passes.
  */
  any = self.new {
    name = "any";
    verify = _: true;
    apply = null;
  };

  /**
    Accepts no values - always fails.
  */
  never = self.new {
    name = "never";
    verify = _: false;
    apply = null;
  };

  /**
    Accepts an integer.
  */
  int = self.new {
    name = "int";
    verify = isInt;
    apply = null;
  };

  /**
    Accepts a float.
  */
  float = self.new {
    name = "float";
    verify = isFloat;
    apply = null;
  };

  /**
    Accepts either an int or a float.
  */
  number = self.new {
    name = "number";
    verify = v: isInt v || isFloat v;
    apply = null;
  };

  /**
    Accepts a boolean.
  */
  bool = self.new {
    name = "bool";
    verify = isBool;
    apply = null;
  };

  /**
    Accepts the value `null`.
  */
  null = self.new {
    name = "null";
    verify = isNull;
    apply = null;
  };

  /**
    Accepts an attribute set.
  */
  attrs = self.new {
    name = "attrs";
    verify = isAttrs;
    apply = null;
  };

  /**
    Accepts a list.
  */
  list = self.new {
    name = "list";
    verify = isList;
    apply = null;
  };

  /**
    Accepts a function.
  */
  function = self.new {
    name = "function";
    verify = isFunction;
    apply = null;
  };

  /**
    Accepts a path.
  */
  path = self.new {
    name = "path";
    verify = isPath;
    apply = null;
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
    apply = null;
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
    apply = null;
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
    verify =
      v:
      v ? name
      && isString v.name
      && v ? verify
      && isFunction v.verify
      && v ? strictVerify
      && isFunction v.verify;
    apply = null;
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
      inherit (t) apply;
    in
    self.new {
      name = "nullOr<${t.name}>";
      verifyNested = verifyVariant: v: v == null || t.${verifyVariant} v;
      # `t` could accept null values and provide apply semantics - so must reverify
      apply = if apply == null then null else v: if t.verify v then apply v else v;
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
      verifyAll = verifyVariant: all t.${verifyVariant};
      inherit (t) apply;
    in
    self.new {
      inherit name;
      verifyNested = verifyVariant: list: isList list && verifyAll verifyVariant list;
      apply = if apply == null then null else map apply;
      explain =
        list:
        "in type '${name}': "
        + (
          if !isList list then
            notOfType "list" list
          else
            # strictVerify is more expensive but strictly more correct, prefer it when performance is not a concern
            "in element: ${explainFirstFailingValue t.strictVerify t.explain list}"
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
      verifyAll = verifyVariant: all t.${verifyVariant};
      inherit (t) apply;
    in
    self.new {
      inherit name;
      verifyNested = verifyVariant: attrs: isAttrs attrs && verifyAll verifyVariant (attrValues attrs);
      apply = if apply == null then null else mapAttrs (_: apply);
      explain =
        attrs:
        "in type '${name}': "
        + (
          if !isAttrs attrs then
            notOfType "attrs" attrs
          else
            explainFirstFailingValue (key: t.strictVerify attrs.${key}) (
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
      name = "union<${joinTypes types}>";
      partitioned = partition (t: t.apply == null) types;
      verifiers =
        verifyVariant:
        map (t: t.${verifyVariant}) (
          # To prevent having to use strictVerify to verify types with apply semantics,
          # a subtype with apply semantics should be checked last
          if partitioned.wrong == [ ] then types else (partitioned.right ++ partitioned.wrong)
        );
    in
    self.new {
      inherit name;
      verifyNested =
        verifyVariant:
        # Putting the error down here makes the type shape-stable, and helps to
        # prevent some infinite recursion errors
        if length partitioned.wrong > 1 then
          throw ''
            type '${name}' specified multiple types with apply semantics.

            These types were: <${joinTypes partitioned.wrong}>

            'types.union' only allows one type to provide apply semantics. This
            prevents an edge case where a type provides a lax verification function,
            and then throws in the apply stage.

            If you're sure that this union is safe, use 'types.unsafe.union'
            with the types in the desired order.''
        else
          v: any (verifier: verifier v) (verifiers verifyVariant);
      explain = v: "in type '${name}': '${toPretty v}' is not a member of the union";
      # TODO: custom error message
      apply =
        if partitioned.wrong == [ ] then
          null
        else
          # Apply if necessary. This only re-verifies one type, rather than all of them.
          let
            inherit (head partitioned.wrong) verify apply;
          in
          v: if verify v then apply v else v;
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
      name = "either<${t1.name},${t2.name}>";
      verify1 = verifyVariant: t1.${verifyVariant};
      verify2 = verifyVariant: t2.${verifyVariant};
      apply1 = t1.apply;
      apply2 = t2.apply;
    in
    self.new {
      inherit name;
      verifyNested =
        verifyVariant:
        if apply1 != null && apply2 != null then
          throw ''
            type '${name}' had both types provide apply semantics.

            To prevent unintuitive behavior, 'types.either' only allows a single type to
            have apply semantics. This preserves important properties, like commutativity
            of types.

            If you're sure that this union is safe, use 'types.unsafe.either'
            with the types in the desired order.''
        else if apply1 == null then
          # To prevent having to use strictVerify to verify types with apply semantics,
          # a subtype with apply semantics must be checked last
          v: verify1 verifyVariant v || verify2 verifyVariant v
        else
          v: verify2 verifyVariant v || verify1 verifyVariant v;
      apply =
        if apply1 == apply2 then
          null
        else if apply1 == null then
          v: if verify1 "strictVerify" v then v else apply2 v
        else
          v: if verify2 "strictVerify" v then v else apply1 v;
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
      verifiers = verifyVariant: map (t: t.${verifyVariant}) types;
      appliers = filter (t: t.apply != null) types;
      name = "intersection<${joinTypes types}>";
    in
    self.new {
      inherit name;
      verifyNested =
        verifyVariant:
        if length appliers > 1 then
          throw ''
            type '${name}' tried to intersect multiple types with 'apply' semantics.

            These types were: <${joinTypes appliers}>

            To prevent unintuitive behavior, 'types.intersection' only allows a single
            type to have apply semantics. This preserves important properties, like commutativity
            of types.

            If you do want multiple application steps to be performed, use 'types.unsafe.intersection'
            with the types in the desired order.''
        else
          v: all (verifier: verifier v) (verifiers verifyVariant);
      # TODO: custom explain message - see unsafe variant
      apply = if appliers == [ ] then null else (head appliers).apply;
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
      verify1 = verifyVariant: t1.${verifyVariant};
      verify2 = verifyVariant: t2.${verifyVariant};
      apply1 = t1.apply;
      apply2 = t2.apply;
      name = "both<${t1.name},${t2.name}>";
    in
    self.new {
      inherit name;
      verifyNested =
        verifyVariant:
        if apply1 != null && apply2 != null then
          throw ''
            type '${name}' had both of its types specify 'apply' semantics.

            To prevent unintuitive behavior, 'types.both' only allows a single type to
            have apply semantics. This preserves important properties, like commutativity
            of types.

            If you do want both application steps to be performed, use 'types.unsafe.both'
            with the types in the desired order.''
        else
          v: verify1 verifyVariant v && verify2 verifyVariant v;
      apply =
        if apply1 == apply2 then
          null
        else if apply1 == null then
          apply1
        else
          apply2;
    };

  rename =
    name: type:
    seq renameMessage (
      warn "types.rename used on type '${name}'" self.new {
        inherit name;
        inherit (type) explain;
        verifyNested = verifyVariant: type.${verifyVariant};
        apply = null; # prevent infrec for existing users
      }
    );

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
        # TODO: does this need the verify arg?
        verifyVariant: types: unknown: verify:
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
                verify = types.${name}.${verifyVariant};
              in
              # optional types don't have to be specified
              v: !v ? ${name} || verify v.${name}
            ) partioned.right
            ++ map (
              name:
              let
                verify = types.${name}.${verifyVariant};
              in
              if unknown then
                v: v ? ${name} && verify v.${name}
              else
                # when unknown = false, the first verifier guarantees that all
                # specified names are unknown, so no need to use ? and check it
                # again
                v: verify v.${name}
            ) partioned.wrong
            # TODO: what is this for?
            ++ (if verify == null then [ ] else [ verify ]);
        in
        v: isAttrs v && all (verifier: verifier v) verifiers;
      verifyNonTotalStruct =
        # TODO: does this need the verify arg?
        verifyVariant: types: unknown: verify:
        let
          noCustomVerify = verify == null;
          verifiers = mapAttrs (_: type: type.${verifyVariant}) types;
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
    name': types:
    let
      mkStruct =
        {
          name ? null,
          total ? true,
          unknown ? false,
          verify ? null,
          explain ? null,
          apply ? false,
        }:
        self.new {
          name = if name != null then name else "struct<${name'}>";
          verifyNested =
            verifyVariant:
            (if total then verifyTotalStruct verifyVariant else verifyNonTotalStruct verifyVariant) types
              unknown
              verify;
          apply =
            if apply != false then
              # Allow the user to break infrec cycles
              apply
            else if all (t: t.apply == null) (attrValues types) then
              null
            else
              let
                appliers = mapAttrs (_: type: type.apply) types;
              in
              mapAttrs (name: if appliers.${name} or null == null then v: v else appliers.${name});
          explain =
            v:
            let
              names = attrNames types;
              explanation = validateAll (
                name:
                if !v ? ${name} then
                  if !total || (types.${name}.__optional or false) then null else "missing member '${name}'"
                else if !types.${name}.strictVerify v.${name} then
                  "in member '${name}': ${types.${name}.explain v.${name}}"
                else
                  null
              ) names;
            in
            "in struct '${name'}': "
            + (
              if !isAttrs v then
                notOfType "attrs" v
              else if explanation != null then
                explanation
              else if !unknown && removeAttrs v names != { } then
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
    let
      create =
        args:
        (self.new (
          args
          // {
            # If the user doesn't supply a verify function, propagate from the "contained" type.
            # If they do supply one, then don't override it.
            ${if !(args ? verify) && !(args ? verifyNested) then "verifyNested" else null} =
              verifyVariant: t.${verifyVariant};
          }
        ))
        // {
          __optional = true;
          override = newArgs: create (args // newArgs);
          # propagate original error, optionalAttr is implementation detail
          # note: this makes .override ignore explain, but overriding explain is
          # silly
          inherit (t) explain;
        };
    in
    create {
      name = "optionalAttr<${t.name}>";
      inherit (t) apply;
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
      apply = null;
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
      name = "tuple<${joinTypes types}>";
      len = length types;
      verifiers =
        verifyVariant:
        genList (
          i:
          let
            verify = (elemAt types i).${verifyVariant};
          in
          v: verify (elemAt v i)
        ) len;
    in
    self.new {
      inherit name;
      verifyNested =
        verifyVariant: v:
        isList v && length v == len && all (verifier: verifier v) (verifiers verifyVariant);
      apply =
        if all (t: t.apply == null) types then
          null
        else
          v:
          genList (
            i:
            let
              inherit (elemAt types i) apply;
            in
            if apply == null then elemAt v i else apply (elemAt v i)
          ) len;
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
          explainFirstFailingFunction (verifiers "strictVerify") explainers tuple;
    };

  # Fast `verify` functions the produce false positives and slower `verifyNested` functions that don't.
  lazy = {
    attrsOf =
      t:
      let
        name = "lazy.attrsOf<${t.name}>";
      in
      self.new {
        inherit name;
        verify = isAttrs;
        verifyNested = verifyVariant: v: isAttrs v && (all t.${verifyVariant} (attrValues v));

        apply =
          if t.apply == null then
            mapAttrs (
              k: v: if t.verify v then v else throw "in type '${name}': in attribute '${k}': ${t.explain v}"
            )
          else
            mapAttrs (
              k: v:
              if t.verify v then t.apply v else throw "in type '${name}': in attribute '${k}': ${t.explain v}"
            );
      };

    listOf =
      t:
      let
        name = "lazy.listOf<${t.name}>";
        verifyAll = verifyVariant: all t.${verifyVariant};
      in
      self.new {
        inherit name;
        verify = isList;
        verifyNested = verifyVariant: list: isList list && verifyAll verifyVariant list;

        apply =
          if t.apply == null then
            map (v: if t.verify v then v else throw "in type '${name}': ${t.explain v}")
          else
            map (v: if t.verify v then t.apply v else throw "in type '${name}': ${t.explain v}");

        explain =
          list:
          "in type '${name}': "
          + (
            if !isList list then
              notOfType "list" list
            else
              "in element: ${explainFirstFailingValue t.strictVerify t.explain list}"
          );
      };
  };

  # Unsafe types

  # Type ordering on creation has an effect on how the type behaves, either in apply-ordering or which apply function is chosen.
  unsafe = {
    /*
      unsafe.both<t1,t2>

      Like 'both', but runs any `apply` functions sequentially, in the order of the types provided.
    */
    both =
      t1: t2:
      let
        verify1 = verifyVariant: t1.${verifyVariant};
        verify2 = verifyVariant: t2.${verifyVariant};
        apply1 = t1.apply;
        apply2 = t2.apply;
        name = "unsafe.all<${t1.name},${t2.name}>";
      in
      self.new {
        inherit name;
        verifyNested = verifyVariant: v: verify1 verifyVariant v && verify2 verifyVariant v;
        apply =
          if apply1 == null then
            if apply2 == null then null else apply2
          else if apply2 == null then
            apply1
          else
            v: apply2 (apply1 v);
      };

    /*
      unsafe.intersection<types...>

      Like 'intersection', but runs all `apply` functions sequentially, in the order of the types provided.
    */
    intersection =
      types:
      assert isList types;
      let
        verifiers = verifyVariant: map (t: t.${verifyVariant}) types;
        appliers = filter (t: t.apply != null) types;
        name = "unsafe.intersection<${joinTypes types}>";
      in
      self.new {
        inherit name;
        verifyNested = verifyVariant: v: all (verifier: verifier v) (verifiers verifyVariant);
        # TODO: custom explain message - see safe variant
        apply = v: foldl' (apply: apply) v appliers;
      };

    /*
      unsafe.either<t1,t2>

      Like 'either', but supports multiple types with apply semantics.
      If a value satisfies multiple types, type provision order takes precedence.
    */
    either =
      t1: t2:
      let
        name = "unsafe.either<${t1.name},${t2.name}>";
        verify1 = verifyVariant: t1.${verifyVariant};
        verify2 = verifyVariant: t2.${verifyVariant};
        apply1 = t1.apply;
        apply2 = t2.apply;
      in
      self.new {
        inherit name;
        verifyNested = verifyVariant: v: verify1 verifyVariant v || verify2 verifyVariant v;
        apply =
          if apply1 == null then
            if apply2 == null then
              null
            else
              # type2 has apply semantics, type1 does not
              v: if verify1 "verify" v then v else apply2 v
          else if apply2 == null then
            # type1 has apply semantics, type2 does not
            # verify in order - this is where it differs from types.either.
            # strictVerify necessary since types with apply semantics may be lazy, and we're making a decision.
            v: if verify1 "strictVerify" v then apply1 v else v
          else
            # Both have apply semantics.
            # Prefer the first type.
            v: if verify1 "strictVerify" v then apply1 v else apply2 v;
      };

    /*
      unsafe.union<types...>

      Like 'union', but supports multiple types with apply semantics.
      If a value satisfies multiple types, type provision order takes precedence.
    */
    union =
      types:
      assert isList types;
      let
        name = "unsafe.union<${joinTypes types}>";
        explain = v: "in type '${name}': '${toPretty v}' is not a member of the union";
      in
      self.new {
        inherit name;
        verifyNested = verifyVariant: v: any (type: type.${verifyVariant} v) types;
        inherit explain;

        # nixpkgs' findFirst with substituted values.
        apply =
          v:
          let
            result = foldl' (
              accumulator: element:
              # Verification which decides what type to use must be strict, and must be applied until the type is found.
              if !accumulator.found && (type: type.strictVerify v) element then
                {
                  found = true;
                  value = element;
                }
              else
                accumulator
            ) { found = false; } types;
          in
          if result.found then
            # Apply the applier if necessary.
            (if result.value.apply != null then result.value.apply v else v)
          else
            (throw (explain v));
      };
  };
})
