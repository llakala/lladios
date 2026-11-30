# Kororā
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

## `types.new`

Declare a custom type.

## `types.toPretty`

Returns a "pretty" string representation of a value.

Like `lib.generators.toPretty`, but with some custom features. Used
internally, but also useful in documentation generation.

### Arguments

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

## `types.string`

Accepts a string.

## `types.any`

Accepts any value - always passes.

## `types.never`

Accepts no values - always fails.

## `types.int`

Accepts an integer.

## `types.float`

Accepts a float.

## `types.number`

Accepts either an int or a float.

## `types.bool`

Accepts a boolean.

## `types.null`

Accepts the value `null`.

## `types.attrs`

Accepts an attribute set.

## `types.list`

Accepts a list.

## `types.function`

Accepts a function.

## `types.path`

Accepts a path.

## `types.pathLike`

Accepts a value that may technically not be a path, but has path-like
properties.

### Examples

```nix
types.pathLike.verify ./foo
-> true
types.pathLike.verify pkgs.git
-> true
types.pathLike.verify "some-string"
-> true
```

## `types.derivation`

Accepts a derivation.

### Example

```nix
types.derivation.verify pkgs.hello
-> true

## `types.type`

Accepts any Korora type.

### Example

```nix
types.type.verify types.bool
-> true
```

## `types.nullOr`

Accepts either `null`, or values accepted by `<t>`.

### Arguments

`t`
: The type to check non-null values.

### Example

```nix
(types.nullOr types.int).verify 7
-> true
```

## `types.listOf`

Accepts a list where all elements are of type `<t>`.

### Arguments

`t`
: The type to check each element.

### Examples

```nix
(types.listOf types.string).verify [ "example" ]
-> true
(types.listOf types.bool).verify []
-> true
```

## `types.attrsOf`

Accepts an attrset where all values are of type `<t>`.

### Arguments

`t`
: The type to check each attribute.

### Examples

```nix
(types.attrsOf types.int).verify { a = 2; }
-> true
(types.attrsOf types.path).verify {}
-> true
```

## `types.union`

Accepts if _any_ of the given types pass.

### Arguments

`types`
: A list of types that can be accepted.

### Examples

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

## `types.either`

Accepts only if either of the given types pass.
Like `types.union`, but slightly faster and more convenient.

### Arguments

`t1`
: The first type that can be accepted.

`t2`
: The second type that can be accepted. Only runs if `t1` fails.

### Examples

```nix
let
  type = types.either types.attrs types.null;
in
type.verify {}
-> true
type.verify null
-> true
```

## `types.intersection`

Accepts a value only if _all_ of the given types pass.

### Arguments

`types`
: A list of types that must all be accepted.

## `types.both`

Accepts only if both of the given types pass.
Like `types.intersection`, but slightly faster and more convenient.

### Arguments

`t1`
: The first type that must be accepted.

`t2`
: The second type that must be accepted.

## `types.rename`

Renames an existing type.

Because some polymorphic types (such as `types.attrsOf`) inherit names from
their subtypes, the name must be changed to prevent a cycle.

### Arguments

`name`
: The new name of the type.

`type`
: The type to be renamed.

### Example

```nix
types.attrsOf (
  types.rename "eitherType" (types.union [
    types.string
    myType
  ])
);
```

## `types.struct`

Accepts an attribute set where only specific attributes are allowed.

### Arguments

`name`
: The name of the struct.

`types`
: An attribute set of types, where each attribute name maps to the type that
  should be used to check it.

### Example

```nix
types.struct "myStruct" {
  foo = types.string;
  bar = types.int;
  baz = types.optionalAttr types.bool;
}
```

### Features

#### Totality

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

#### Unknown attribute names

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

#### Custom invariants

Custom struct verification functions can be added as such:
```nix
(types.struct "testStruct2" {
  x = types.int;
  y = types.int;
}).override {
  verify = v: if v.x + v.y == 2 then "VERBOTEN" else null;
};
```

#### Tips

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

## `types.optionalAttr`

Marks a type as "optional" inside a struct. If an optional attribute isn't
included, the struct will still pass.

### Arguments

`t`
: The type that should be checked if the attribute is present.

### Example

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

## `types.enum`

Accepts any of the given values.

### Arguments

`values`
: A list of values that are accepted. Unrestricted in type - any value is allowed.

### Examples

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

## `types.tuple`

Accepts a list where each element matches the type at that index.

### Arguments

`types`
: A list of types, where the type at index `i` will verify the list element at index `i`.

### Example

```nix
(types.tuple [ types.int types.bool ]).verify [ 1 false ]
-> true
```


