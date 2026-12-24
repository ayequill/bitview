# Warnings

A warning goes to **one person** first. If nobody answers, the office gets a call.

```mermaid
sequenceDiagram
    autonumber
    participant G as Gauge
    participant I as Ingest
    participant W as Warnings
    participant P as Phones
    participant D as Duty officer

    G->>I: Reading, 4.2 m
    I->>+W: Above limit
    W->>W: Merge
    W->>P: Notify
    loop Every 2 minutes
        P-)D: Text message
    end
    alt Answered
        D-->>P: On my way
        P-->>W: Answered
        W-->>I: Confirmed
    else No answer
        W->>P: Call the office
        W->>I: Escalated
    end
    G->>I: Reading, 3.6 m
    I->>W: Below limit
    Note over W: Wait 15 minutes
    W-->>-I: Closed
```

## Life of a warning

```mermaid
stateDiagram-v2
    [*] --> Open
    Open --> Sent: notify
    Sent --> Answered: reply
    Sent --> Escalated: no reply
    Escalated --> Answered: taken over
    Answered --> Closed: level falls
    Closed --> [*]
```

The level has to stay under the limit for **15 minutes** before a warning closes. Otherwise a slow swell would open and close it all night.

## Wording

- Say where, how high and since when.
- Give the next high tide.
- Leave out advice. The harbour office decides what people should do.
