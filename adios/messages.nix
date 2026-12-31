let
  inherit (builtins)
    attrNames
    concatStringsSep
    filter
    head
    length
    trace
    ;

  traceMessage = msg: trace msg null;
  printList = list: "[${concatStringsSep ", " list}]";

  typeOf =
    let
      inherit (builtins) typeOf;
    in
    v:
    let
      vType = typeOf v;
    in
    if vType == "lambda" then
      "function"
    else if vType == "set" then
      "attrs"
    else
      vType;
in
{
  calledModuleWarning = traceMessage ''
    Calling modules directly within an Adios tree has been deprecated.
    Instead, the options for an input should be specified inside `inputs.$name.options`. The result is then stored in `results.$name`.

    See the lladios changelog for rationale and a migration guide:
    https://github.com/llakala/lladios/blob/main/CHANGELOG.md#new-format-for-calling-options'';

  awaitWarning = traceMessage ''
    At least one of your Adios modules used 'promise.map', which has been renamed to 'await'.

    See the lladios changelog for rationale and a migration guide:
    https://github.com/llakala/lladios/blob/main/CHANGELOG.md#promise-map-moved'';

  callingAdiosWarning = traceMessage ''
    Calling `adios root {}` has been deprecated in favor of a new `adios.eval` API.
    This function only takes `root`, and returns a new module schema that's more user-friendly.

    See the lladios changelog for rationale and a migration guide:
    https://github.com/llakala/lladios/blob/main/CHANGELOG.md#new-module-structure'';

  mergeMovedError = throw ''
    'adios.lib.merge' has been moved to 'adios.merge'.
    The new location allows `merge` to be conveniently destructured in a file's toplevel parameters.

    See the lladios changelog for rationale and a migration guide:
    https://github.com/llakala/lladios/blob/main/CHANGELOG.md#merge-moved'';

  mkMissingParamsError =
    self: errorContext: options: params:
    let
      missingNames = filter (param: !options ? ${param}) (attrNames params);
    in
    throw "${errorContext} ${self.path}: tried to set nonexistent ${
      if length missingNames == 1 then
        "option '${head missingNames}'"
      else
        "options '${printList missingNames}'"
    }, valid options were '${printList (attrNames options)}'";

  mkBadDefError =
    path: def:
    let
      defType = typeOf def;
      baseMessage = "in module '${path}': module is of type '${defType}', but Adios modules should be attrsets.";
    in
    throw (
      if defType != "function" then
        baseMessage
      else
        ''
          ${baseMessage}
          hint: since your module is a function, you probably expected it to be called with
          'adios' automatically. To do this, use 'adios.lib.importModules' on a directory.''
    );
}
