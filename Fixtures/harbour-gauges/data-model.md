# Data model

Levels are whole **millimetres**. Times are UTC.

```mermaid
erDiagram
    STATION ||--|{ GAUGE : has
    STATION ||--o{ WARNING : raises
    STATION }|--|{ CONTACT : calls
    GAUGE ||--o{ VISIT : needs
    GAUGE ||--o{ READING : sends
    WARNING ||--|{ DELIVERY : sends
    CONTACT ||--o{ DELIVERY : receives

    STATION {
        int id
        string name
        int warning_mm
    }
    GAUGE {
        int id
        int station_id
        string public_key
        date installed_on
    }
    WARNING {
        int id
        int station_id
        datetime opened_at
        datetime closed_at
    }
    CONTACT {
        int id
        string full_name
        string phone_number
        bool on_duty
    }
    VISIT {
        int gauge_id
        date visited_on
        string notes
    }
    READING {
        bigint id
        int gauge_id
        datetime taken_at
        int level_mm
    }
    DELIVERY {
        int warning_id
        int contact_id
        datetime sent_at
        datetime answered_at
    }
```

A reading is never changed, so what a gauge sent can always be read back.
