# From gauge to warning

Every gauge reports **once a minute**, and every reading takes this path.

```mermaid
flowchart TD
    pier([North Pier]) --> signed
    lock([South Lock]) --> signed
    buoy([Outer buoy]) --> signed
    signed{Signed?} -- yes --> range{In range?}
    signed -- no --> reject[Reject and count]
    range -- yes --> smooth[Remove wave noise]
    range -- no --> hold[Quarantine]
    smooth --> level{Above limit?}
    level -- yes --> send
    level -- no --> history

    subgraph warn [Warn]
        send[Notify duty officer] --> ack{Answered?}
        ack -- no --> wait[Wait 2 minutes]
        wait --> send
        ack -- yes --> close[Log the reply]
    end

    subgraph keep [Keep]
        history[(History)] --> hourly[Hourly summary]
        hourly --> chart[Tide chart]
    end
```

## Checks

| Check | Rule | If it fails |
|:--|:--|:--|
| Signature | Signed with the key of that gauge | Rejected |
| Range | Between -2.0 m and 9.5 m | Quarantined |

## Wave noise

The level is the median of the last five readings. A median ignores a single splash, where a mean would move with it.

## Replay

Readings are kept as they arrived, so a day can be run again after a rule changes. Warnings are never sent from a replay.
