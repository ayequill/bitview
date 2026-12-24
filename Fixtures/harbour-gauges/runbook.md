# When a gauge goes quiet

Start here if a gauge has sent nothing for **ten minutes**.

```mermaid
flowchart LR
    quiet([Gauge quiet]) --> others{Others too?}
    others -- yes --> link[Check the link]
    others -- no --> battery{Battery low?}
    battery -- yes --> visit[Plan a visit]
    battery -- no --> restart[Restart it]
```

1. Mark the gauge as **out of service**, so its old level is not used.
2. Under 3.3 V, take a spare battery with you.
3. Write down what you found, even if it was nothing.

- [x] Label every cable at North Pier
- [ ] Order a spare for South Lock
