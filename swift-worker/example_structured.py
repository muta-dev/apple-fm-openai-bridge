import json

from openai import OpenAI


client = OpenAI(
    base_url="http://127.0.0.1:11435/v1",
    api_key="local-not-used",
)

response = client.chat.completions.create(
    model="apple-system",
    temperature=0,
    messages=[
        {
            "role": "system",
            "content": (
                "Evaluate whether the candidate website belongs to the same "
                "vendor as the supplied music-production plug-in. Use only "
                "the supplied evidence."
            ),
        },
        {
            "role": "user",
            "content": """
Plugin:
- Product: SSL Native Bus Compressor 2
- Manufacturer: Solid State Logic
- Category: audio effect plug-in

Candidate website:
- Organization: SSL Corp
- Products: TLS certificates, PKI, website security
""".strip(),
        },
    ],
    response_format={
        "type": "json_schema",
        "json_schema": {
            "name": "vendor_url_assessment",
            "strict": True,
            "schema": {
                "type": "object",
                "properties": {
                    "relationship": {
                        "type": "string",
                        "enum": ["same_vendor", "unrelated", "ambiguous"],
                        "description": "Relationship between the plug-in vendor and website",
                    },
                    "confidence": {
                        "type": "number",
                        "minimum": 0,
                        "maximum": 1,
                    },
                    "matched_evidence": {
                        "type": "array",
                        "items": {"type": "string"},
                        "maxItems": 6,
                    },
                    "conflicting_evidence": {
                        "type": "array",
                        "items": {"type": "string"},
                        "maxItems": 6,
                    },
                },
                "required": [
                    "relationship",
                    "confidence",
                    "matched_evidence",
                    "conflicting_evidence",
                ],
                "additionalProperties": False,
            },
        },
    },
)

content = response.choices[0].message.content
assert content is not None
print(json.dumps(json.loads(content), ensure_ascii=False, indent=2))
