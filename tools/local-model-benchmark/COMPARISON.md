# Local model comparison

Hardware: Ryzen 5 7535U, approximately 23 GiB RAM. Both models ran on CPU with Ollama 0.40.13, context 4096, temperature 0, and a 220-token output limit. Qwen3.5 thinking was disabled. The same prompt and original images were used. Requests ran sequentially. Timings include prompt processing and generation, with model loading included on the first request.

| Model | Input | Correct categories | Median seconds | Range seconds |
|---|---|---|---|---|
| Qwen2.5-VL 3B | Text | 8/15 (53.3%) | 7.30 | 5.89–21.17 |
| Qwen2.5-VL 3B | Text + photo | 1/3 (33.3%) | 127.77 | 126.13–128.09 |
| Qwen3.5 9B | Text | 14/15 (93.3%) | 20.90 | 18.68–32.83 |
| Qwen3.5 9B | Text + photo | 3/3 (100.0%) | 136.52 | 134.33–137.36 |

Qwen3.5 missed DEMO-15: Furniture was predicted for a sticking hall-room door, while the dataset expects Residential. Explicit category definitions should clarify this boundary.

The test contains 15 English fictional complaints and three synthetic photos. Photo requests include the original complaint text, so this does not establish image-only accuracy. Scores include malformed or failed responses as incorrect. Qwen2.5 DEMO-08 failed JSON parsing, so its score combines routing and output failures. Bangla, emergency detection, sensitive classification, concurrency and end-to-end app performance remain untested. Draft factuality was not scored systematically. High category accuracy on this small dataset does not establish general accuracy.

Recommendation: use Qwen3.5 9B as the next accuracy candidate, add explicit category definitions, evaluate on new held-out complaints, and investigate reduced image resolution before app integration.

Reproduce with `python benchmark.py --model qwen3.5:9b --output results-qwen35-9b.json`. Existing application code was not changed.
