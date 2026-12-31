{ adios }:

let
  inherit (builtins)
    attrNames
    concatMap
    head
    listToAttrs
    match
    pathExists
    readDir
    ;

  matchNixFile = match "(.+)\\.nix$";
in
{
  directory,
  args ? adios,
}:
let
  files = readDir directory;
in
listToAttrs (
  concatMap (
    name:
    if files.${name} == "directory" then
      if pathExists (directory + "/${name}/default.nix") then
        [
          {
            inherit name;
            value = import (directory + "/${name}") args;
          }
        ]
      else
        [ ]
    else
      let
        m = matchNixFile name;
        moduleName = head m;
      in
      if m != null && name != "default.nix" then
        [
          {
            name =
              if files ? ${moduleName} then
                throw ''
                  Module ${moduleName} was provided by both:
                  - ${directory}/${moduleName}/default.nix
                  - ${name}

                  This is ambigious. Restructure your code to not have ambigious module names.
                ''
              else
                moduleName;
            value = import (directory + "/${name}") args;
          }
        ]
      else
        [ ]
  ) (attrNames files)
)
