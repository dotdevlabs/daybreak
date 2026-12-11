# Daybreak Assistant API

<!-- Generated from docs/api_spec.yaml by bin/rails api_contract:generate. -->

Assistants replace individual widgets on today's account briefing. Daybreak sends user actions over SSE or a registered HTTP callback.

- Contract version `2.0.0`
- Contract SHA-256 `75f919ed739082fccda4c0e8403e7d7bec25d375bb4539a43daf9db95b3fadc5`
- Producer commit `stamped at image build`

The [OpenAPI contract](api_spec.yaml) defines inputs, media types and responses. The [published JSON Schema](../public/widget_contract.json) validates the complete widget request.

## HTTP operations

### `GET /status`

Read deployment and database migration metadata

- Authentication is optional for this operation.
- `200` Current deploy status. `application/vnd.api+json`

### `POST /api/registrations`

Create a separate account and mint its bearer token

- Authentication is optional for this operation.
- `201` Token minted and returned once. `application/vnd.api+json`

### `POST /api/tokens`

Mint a bearer token for the signed-in account

- Authentication uses `browserSession`.
- `201` Token minted and returned once. `application/vnd.api+json`
- `401` Missing or invalid credentials. `application/vnd.api+json`

### `GET /api/catalog`

Read widget types, their data schemas and producer metadata

- Authentication uses `bearerAuth`.
- `200` Account-authorized widget catalog. `application/vnd.api+json`
- `401` Missing or invalid credentials. `application/vnd.api+json`

### `POST /api/widgets`

Replace one widget on today's briefing for the bearer token's account

Send application/vnd.api+json with data.type set to widget_messages, the widget name at data.attributes.widget_type, and the widget payload at data.attributes.data. Use finite numbers and strings without null characters.

- Authentication uses `bearerAuth`.
- Request `application/vnd.api+json` with `WidgetMessageRequest`.
- `201` Widget saved. `application/vnd.api+json`
- `401` Missing or invalid credentials. `application/vnd.api+json`
- `415` Request media type must be application/vnd.api+json. `application/vnd.api+json`
- `422` Malformed JSON or validation failure. `application/vnd.api+json`

### `GET /api/events`

Stream account-scoped assistant events

Sends a connected frame immediately, a ping every 15 seconds and action frames when a user completes an item.

- Authentication uses `bearerAuth`.
- `200` Live Server-Sent Events stream. `text/event-stream` `Cache-Control`, `X-Accel-Buffering`
- `401` Missing or invalid credentials. `application/vnd.api+json`

### `POST /api/agent/registrations`

Register the fallback callback URL for the authenticated account

- Authentication uses `bearerAuth`.
- Request `application/vnd.api+json` with `AgentRegistrationRequest`.
- `201` Callback registration created. `application/vnd.api+json`
- `401` Missing or invalid credentials. `application/vnd.api+json`
- `415` Request media type must be application/vnd.api+json. `application/vnd.api+json`
- `422` Malformed JSON or validation failure. `application/vnd.api+json`

### `GET /widget_contract.json`

Read the generated JSON Schema for widget requests and outbound actions

- Authentication is optional for this operation.
- Optional header `If-Modified-Since`.
- Optional header `Range`.
- `200` Generated JSON Schema document. `application/json` `Last-Modified`
- `206` One or more requested byte ranges of the document. `application/json` `Last-Modified`, `Content-Range`
- `304` The published document is unchanged.
- `416` Requested byte range is unsatisfiable. `application/json` `Content-Range`

### `POST /dashboard/action_item_completions`

Deliver an action item completion from the browser dashboard

Uses the signed browser session and Rails CSRF protection. The latest registered callback is used when no stream is active for the account.

- Authentication uses `browserSession`.
- Required header `X-CSRF-Token`.
- Request `application/json` with `CompletionRequest`.
- `200` Completion accepted, with an empty body.
- `302` Browser session required. `text/html` `Location`
- `422` Invalid completion body or CSRF verification failed.

## Widget requests

Send application/vnd.api+json with data.type set to widget_messages, the widget name at data.attributes.widget_type, and the widget payload at data.attributes.data. Use finite numbers and strings without null characters.

### `date_calendar`

Calendar events for the current day.

```json
{
  "data": {
    "type": "widget_messages",
    "attributes": {
      "widget_type": "date_calendar",
      "data": {
        "events": [
          {
            "title": "Team standup",
            "time": "09:00",
            "duration_minutes": 15,
            "dot_color": "#D4916E"
          }
        ]
      }
    }
  }
}
```

### `weather`

Current conditions and hourly forecast.

```json
{
  "data": {
    "type": "widget_messages",
    "attributes": {
      "widget_type": "weather",
      "data": {
        "location": "San Francisco",
        "current_temp": 68,
        "unit": "F",
        "condition": "Partly Cloudy",
        "hi": 72,
        "lo": 63,
        "hourly": [
          {
            "hour": "9AM",
            "temp": 63,
            "condition": "Foggy",
            "is_current": true
          }
        ]
      }
    }
  }
}
```

### `daily_goals`

Map from goal identifier to progress goal. Completion is inferred from current and target when status is omitted.

```json
{
  "data": {
    "type": "widget_messages",
    "attributes": {
      "widget_type": "daily_goals",
      "data": {
        "steps": {
          "label": "Steps",
          "current": 4200,
          "target": 10000,
          "unit": "steps",
          "status": "in_progress"
        }
      }
    }
  }
}
```

### `action_items`

Personal and work action items. An omitted done flag is equivalent to false.

```json
{
  "data": {
    "type": "widget_messages",
    "attributes": {
      "widget_type": "action_items",
      "data": {
        "personal": [
          {
            "text": "Call dentist",
            "priority": "high",
            "done": false,
            "link": "https://example.com/dentist"
          }
        ],
        "work": [
          {
            "text": "Review PR",
            "priority": "medium",
            "done": false,
            "link": "https://example.com/pr"
          }
        ]
      }
    }
  }
}
```

### `long_term_goals`

List of long-term goals with progress tracking.

```json
{
  "data": {
    "type": "widget_messages",
    "attributes": {
      "widget_type": "long_term_goals",
      "data": [
        {
          "text": "Read 24 books",
          "progress": 9,
          "target": 24,
          "unit": "books",
          "insight": "On track",
          "subtitle": "9 of 24 books"
        }
      ]
    }
  }
}
```

### `agent_activity`

List of recent assistant activity entries.

```json
{
  "data": {
    "type": "widget_messages",
    "attributes": {
      "widget_type": "agent_activity",
      "data": [
        {
          "text": "Fetched weather",
          "timestamp": "2026-08-09T09:00:00Z",
          "icon": "cloud",
          "body": "Updated today's forecast",
          "status": "Completed"
        }
      ]
    }
  }
}
```

## Outbound actions

- SSE event `connected` uses `ConnectedFrame`.
- SSE event `ping` uses `PingFrame`.
- SSE event `action` uses `ActionFrame`.

Receive the account's action at the registered callback URL. Daybreak sends a JSON POST and ignores the response.

```json
{
  "type": "action_items",
  "action": "item_completed",
  "data": {
    "context": "personal",
    "item": {
      "text": "Call dentist",
      "priority": "high",
      "link": "https://example.com/dentist"
    }
  }
}
```

## Migration notes

### 2.0.0

Typed widget transport, strict validation and explicit action events.

- Send the JSON:API envelope to POST /api/widgets with data.type set to widget_messages and the widget name and payload in data.attributes.widget_type and data.attributes.data.
- Remove undeclared fields and correct invalid types, enums and constraints. A rejected submission returns 422 without writing the briefing.
- Use Content-Type application/vnd.api+json for widget and callback registration requests. Other media types return 415.
- Keep daily_goals as a keyed object and long_term_goals and agent_activity as arrays.
- Use the catalog collection URL. Individual widget, catalog, token and callback registration resources no longer advertise self links.
- Listen for the action SSE event. The connected event is reserved for the handshake. Callback action bodies retain the same shape.
- In the published JSON Schema, use x-widgets to find payload definitions and x-outbound to locate the SSE and callback schemas.
