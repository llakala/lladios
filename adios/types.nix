{ korora }:

let
  inherit (builtins) isFunction;
  inherit (korora)
    any
    attrs
    attrsOf
    either
    function
    listOf
    new
    optionalAttr
    rename
    string
    struct
    type
    ;

  modules = {
    types = attrsOf (either type (rename "subtypedef" modules.types));

    normalOption =
      (struct "option" {
        inherit type;
        description = string;
        default = any;
        mutatorType = type; # deprecated
        mergeFunc = function;
        merge = function;
        mutators = listOf string;
        example = any;
      }).override
        {
          # since most attributes are rarely specified, we opt into the lazier
          # algorithm, and manually verify that `type` is specified
          total = false;
          verify =
            option:
            option ? type
            # if mutators are set, then merge XOR mergeFunc must be set
            && (!option ? mutators || (option ? merge != option ? mergeFunc));
          explain =
            option:
            if !option ? type then
              "missing member 'type'"
            else if !option ? merge && !option ? mergeFunc then
              "if 'mutators' are specified, 'merge' must be as well"
            else
              "'merge' and 'mergeFunc' are disjoint, and 'mergeFunc' is deprecated";
        };

    subOptions = struct "subOptions" {
      options = attrsOf modules.option;
      description = optionalAttr string;
      example = optionalAttr any;
    };

    # to make sure custom error messages are preserved, we don't use types.union
    # from korora, and instead choose which type to use based on whether the
    # option contains sub-options
    option =
      let
        verifyNormalOption = modules.normalOption.verify;
        explainNormalOption = modules.normalOption.explain;
        verifySubOptions = modules.subOptions.verify;
        explainSubOptions = modules.subOptions.explain;
      in
      new {
        name = "option";
        verify = v: if v ? options then verifySubOptions v else verifyNormalOption v;
        explain = v: if v ? options then explainSubOptions v else explainNormalOption v;
      };

    input =
      (struct "input" {
        from = korora.new {
          name = "from";
          verify = isFunction;
        };
        options = attrs;
      }).override
        {
          total = false; # improves performance, since we simply iterate through all specified attributes. TODO: check
          verify = attrs: attrs ? from;
          explain = attrs: "'from' must be specified";
        };

    mutation = attrs;

    lib = attrsOf (either function (rename "sublib" modules.lib));

    assertions = listOf (
      struct "assertion" {
        verify = function;
        explain = function;
      }
    );
  };

in
korora // { inherit modules; }
