# Apple Foundation Models → OpenAI-compatible local bridge

A local experiment harness for calling `SystemLanguageModel` from Python through
an OpenAI-compatible `POST /v1/chat/completions` endpoint.

## Architecture

```text
Python / OpenAI SDK / evaluation scripts
              |
      HTTP: /v1/chat/completions
              |
         FastAPI adapter
   - OpenAI request compatibility
   - JSON Schema validation/normalization
              |
        JSON Lines over stdio
              |
      Swift Foundation Models worker
   - LanguageModelSession
   - DynamicGenerationSchema
              |
       SystemLanguageModel.default
```

The Python process owns the compatibility surface and JSON Schema compiler. The
Swift worker only translates a small ordered schema IR into Foundation Models
objects and runs inference.

## Requirements

- Apple silicon Mac
- macOS 26 or later
- Xcode 26 / Swift 6.2 or later
- Apple Intelligence enabled and model assets ready
- Python 3.11 or later recommended

## Setup

```bash
cd apple-fm-openai-bridge

python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt

swift build -c release --package-path swift-worker
python server.py
```

Check model availability:

```bash
curl http://127.0.0.1:11435/healthz
```

Run the examples:

```bash
python example.py
python example_structured.py
```

OpenAI clients use:

```text
base_url = http://127.0.0.1:11435/v1
api_key  = any non-empty dummy string
model    = apple-system
```

## Structured `response_format`

`response_format.type=json_schema` is compiled to Apple's
`DynamicGenerationSchema`, then passed to
`LanguageModelSession.respond(to:schema:...)`. The returned `GeneratedContent`
is serialized with `jsonString` and placed in `message.content`.

```python
from openai import OpenAI

client = OpenAI(
    base_url="http://127.0.0.1:11435/v1",
    api_key="local-not-used",
)

completion = client.chat.completions.create(
    model="apple-system",
    temperature=0,
    messages=[
        {"role": "user", "content": "Classify this candidate website."},
    ],
    response_format={
        "type": "json_schema",
        "json_schema": {
            "name": "assessment",
            "strict": True,
            "schema": {
                "type": "object",
                "properties": {
                    "verdict": {
                        "type": "string",
                        "enum": ["accept", "reject", "ambiguous"],
                    },
                    "confidence": {
                        "type": "number",
                        "minimum": 0,
                        "maximum": 1,
                    },
                    "evidence": {
                        "type": "array",
                        "items": {"type": "string"},
                        "maxItems": 8,
                    },
                },
                "required": ["verdict", "confidence", "evidence"],
                "additionalProperties": False,
            },
        },
    },
)

print(completion.choices[0].message.content)
```

### Supported JSON Schema subset

- closed objects: `type`, `properties`, `required`, `additionalProperties: false`
- nested objects and arrays
- local `$ref` through `$defs` or `definitions`, expanded by the Python layer
- `string`, `integer`, `number`, `boolean`, `array`, and `object`
- string `enum` and string `const`
- string-literal `anyOf`
- numeric `minimum` / `maximum`
- array `minItems` / `maxItems`
- `title`, `description`, `default`, and `examples` metadata

The compiler rejects unsupported schemas instead of silently falling back to
prompt-generated JSON.

### Deliberate limitations on macOS 26

- Every object property must appear in `required`.
- Nullable schemas and `null` are rejected.
- General object unions, `oneOf`, `allOf`, conditional schemas, tuple arrays,
  arbitrary `additionalProperties`, `pattern`, `format`, and string-length
  constraints are rejected.
- `response_format.type=json_object` is rejected because an arbitrary-key object
  cannot be represented as a closed `DynamicGenerationSchema`. Use
  `json_schema` instead.

## Current compatibility surface

Implemented:

- `GET /v1/models`
- `POST /v1/chat/completions`
- text-only messages
- `system`, `developer`, `user`, and `assistant` roles
- non-streaming responses
- `temperature=0` mapped to greedy sampling
- other temperature values mapped to `GenerationOptions(temperature:)`
- OpenAI-style `response_format.type=json_schema`
- one inference at a time

Not implemented:

- streaming/SSE
- OpenAI tool/function calling
- multimodal message content
- token accounting
- `max_tokens`
- persistent native `LanguageModelSession` state

A fresh `LanguageModelSession` is created for each HTTP request. Clients should
send the complete message history. This removes hidden session state from evals
and makes repeated task runs easier to compare.

## Schema compiler tests

```bash
python -m py_compile server.py example.py example_structured.py
python -m pytest test_schema_compiler.py
```

## Safety and networking

The server binds to `127.0.0.1` by default. Do not expose it on a public
interface without authentication, request limits, and input-size limits.
