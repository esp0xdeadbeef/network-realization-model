# Resolve a contract path against the bundle document.
#
# Path segments: "**" descends zero or more levels, "*" matches one key/index,
# anything else is that key (or list index). ONLY COMPLETE MATCHES are returned,
# so `**.a.b` yields the `b` nodes, never the ancestors it passed through.
def walk_path($doc; $segs):
  if ($segs | length) == 0 then [ $doc ]
  elif $segs[0] == "**" then
    ( walk_path($doc; $segs[1:])
      + (if   ($doc | type) == "object" then [ $doc | to_entries[] | .value | walk_path(.; $segs)[] ]
         elif ($doc | type) == "array"  then [ $doc[] | walk_path(.; $segs)[] ]
         else [] end) )
  elif $segs[0] == "*" then
    (if   ($doc | type) == "object" then [ $doc | to_entries[] | .value | walk_path(.; $segs[1:])[] ]
     elif ($doc | type) == "array"  then [ $doc[] | walk_path(.; $segs[1:])[] ]
     else [] end)
  else
    (if ($doc | type) == "object" and ($doc | has($segs[0])) then
       $doc[$segs[0]] | walk_path(.; $segs[1:])
     elif ($doc | type) == "array" then
       ($segs[0] | tonumber? // null) as $i
       | if $i != null and $i >= 0 and $i < ($doc | length)
         then $doc[$i] | walk_path(.; $segs[1:]) else [] end
     else [] end)
  end;

def shape_ok($shape):
  if   $shape == "string"  then type == "string"
  elif $shape == "number"  then type == "number"
  elif $shape == "object"  then type == "object"
  elif $shape == "array"   then type == "array"
  elif $shape == "boolean" then type == "boolean"
  else true end;

# A bundle carries policy scope when some interface publishes a policy table.
# `profile = "full"` entries are only demanded of such a bundle; a `wan -> lan`
# bundle must be renderable with none of them.
def has_policy_scope:
  [ .. | objects | .effectiveRuntimeRealization?.interfaces? // empty | to_entries[]?
    | .value | (.policyRoutingAllocation?.tableId? // empty), (.backingRef?.lane?.tableId? // empty)
  ] | length > 0;

. as $doc
| has_policy_scope as $full
| [ $contract[]
    | select(.pending != true)
    | . as $c
    | (walk_path($doc; $c.path)) as $nodes
    # A contract entry that resolves nowhere is a defect when the fact is
    # REQUIRED, or when it is a bundle fact that the producer should publish
    # (`scope` absent). Binding facts and alternative spellings are allowed to be
    # absent in a bundle that has no platform binding / uses the other spelling.
    | select(
        (($nodes | length) > 0 and (($nodes | map(shape_ok($c.shape)) | all) | not))
        or (($nodes | length) == 0
            and (
              ($c.required // false)
              or (
                (($c.scope // "bundle") == "bundle")
                and ((($c.profile // "minimal") == "minimal") or $full)
              )
            ))
      )
    | "\($c.path | join(".")) [\($c.shape)\(if $c.required then ", required" else "" end)]: "
      + (if ($nodes | length) == 0 then "resolves nowhere" else "shape mismatch (\($nodes | map(type) | unique | join(",")))" end)
      + " -- \($c.why)"
  ]
| join("\n")
