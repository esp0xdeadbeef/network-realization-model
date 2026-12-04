# The model-contract facts a renderer used to check itself, checked on the bundle.
#
# Ported from network-renderer-nixos/s88/ControlModule/render/model-contract-diagnostics.nix
# (deleted: it read controlPlane.model, the legacy direct-CPM shape). Each finding
# names the row and the layer that must fix it — CPM/the producer, never a renderer.
#
# Every walk is `.. | objects | select(has(...))` so a collection that is a list in
# one producer and an attrset in another cannot make the check itself crash: a
# check that dies is worse than one that finds nothing.

def dnsTargets:
  [ .. | objects
    | select((.services?.dns? // null) | type == "object")
    | select((.services?.dns? | length) > 0)
    | { target: (.role // .unitName // "<unnamed>"), dns: .services?.dns? } ];

def reservationSources:
  [ .. | objects
    | select((.reservationSource // null) | type == "object")
    | .reservationSource ];

def runtimeV6Prefixes:
  [ .. | objects
    | select(.family? == "ipv6" and .allocation? == "runtime") ];

def pppoeClients:
  [ .. | objects
    | select((.services?.pppoe?.client? // null) | type == "object")
    | .services?.pppoe?.client? ];

def ingressAuthorities:
  [ .. | objects
    | select((.publicIngressTupleAuthority // null) | type == "object")
    | { authority: .publicIngressTupleAuthority,
        service: (.publicIngressTupleAuthority?.targetService? // .to?.name? // null) } ];

[
  ( dnsTargets[]
    | select(
        ((.dns?.recursionMode? // null) == null)
        and ((.dns?.roles?.recursion? // null) | type != "object")
        and ((.dns?.localForwardZones? // []) | length == 0)
        and ((.dns?.requesterPolicies? // []) | length == 0)
        and ((.dns?.localOnlyPolicy? // null) | type != "object")
      )
    | "C1 DNS_RECURSION_INTENT_ABSENT [intent]: target \"\(.target)\" declares DNS without an intent-driven recursion contract (FS-540-HDS-010-SDS-010-SMS-042)"
  ),
  ( reservationSources[]
    | select((.sourceClass // "") == "protected")
    | select((.namePublication // null) | type != "object")
    | "C2 PROTECTED_RESERVATION_NAME_PUBLICATION_MISSING [inventory]: protected reservation source without namePublication (FS-560-HDS-010-SDS-010-SMS-050)"
  ),
  ( select((runtimeV6Prefixes | length) > 0 and (pppoeClients | length) > 0)
    | pppoeClients[]
    | select((.ipv6 // null) | type != "object")
    | "C3 PPPOE_IPV6_PD_CONTRACT_MISSING [inventory]: runtime IPv6 prefixes exist but the PPPoE client states no DHCPv6-PD contract (FS-800-HDS-030-SDS-020-SMS-020)"
  ),
  ( ingressAuthorities as $all
    | [ $all[]
        | select((.authority.translationMode // "") == "napt")
        | select(((.authority.family // "ipv4") == "ipv4"))
        | . as $v4
        | select($v4.service != null)
        | ([ $all[]
             | select((.authority.family // "") == "ipv6")
             | select((.authority.translationMode // "") == "none")
             | select(.service == $v4.service)
           ] | length) as $peers
        | select($peers == 0)
        | "C4 PUBLIC_INGRESS_IPV6_AUTHORITY_MISSING [intent]: service \"\($v4.service)\" has IPv4 NAPT authority but no scoped IPv6 no-translation ingress (FS-310-HDS-010-SDS-010-SMS-075)"
      ]
  )
] | flatten | unique | join("\n")
