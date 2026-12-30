# Qwen2.5-VL 3B local benchmark

Runtime: Ollama 0.40.13, qwen2.5vl:3b, 100% CPU, context 4096, temperature 0, output limit 220 tokens.
Hardware: Ryzen 5 7535U, approximately 23 GiB system RAM, integrated Radeon graphics.

Dataset: 15 fictional English complaints, with three synthetic photos. Category names were supplied without detailed definitions. No Gemini calls or application fallback were used. Requests were sequential. Timing includes loading, prompt processing and generation. First request includes initial model loading.

| Input | Correct category | Accuracy | Median seconds | Min seconds | Max seconds |
|---|---|---|---|---|---|
| Text | 8/15 | 53.3% | 7.30 | 5.89 | 21.17 |
| Text + photo | 1/3 | 33.3% | 127.77 | 126.13 | 128.09 |

## Category errors

| ID | Photo | Expected | Predicted |
|---|---|---|---|
| DEMO-01 | False | Electrical | HVAC/Civil |
| DEMO-02 | False | Plumbing | Sanitation |
| DEMO-08 | False | Electrical | Unterminated string starting at: line 4 column 18 (char 101) |
| DEMO-09 | False | Residential | Academic |
| DEMO-11 | False | Administrative | Academic |
| DEMO-12 | False | IT Support | Academic |
| DEMO-14 | False | Plumbing | Sanitation |
| DEMO-02 | True | Plumbing | Sanitation |
| DEMO-04 | True | HVAC/Civil | Academic |

## Assessment

This baseline needs category definitions and evaluation before app integration. Photo processing on CPU is slow. DEMO-12 added unsupported details about the projector and its connection, despite the instruction to preserve facts. Category accuracy does not measure draft factuality. Photo cases contain the complaint text and do not establish image-only accuracy. Bangla, voice, emergency detection, sensitive classification, concurrent use and performance with the full application running were not tested. The small demo dataset does not establish general accuracy.

Reproduce with `python benchmark.py` after starting Ollama. Raw outputs and timings are in results.json. Existing app code was not modified.
