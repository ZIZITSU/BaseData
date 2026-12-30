# Local complaint model evaluation

The dataset contains 15 fictional English campus complaints and three
AI-generated photos copied from the project demo dataset. It contains no
real complainant records. Photo cases also include the complaint text.

Install Python and Ollama, then run from this directory:

```sh
ollama pull qwen3.5:9b
python benchmark.py --model qwen3.5:9b --output results-new.json
```

Use a new output filename to preserve the recorded results. See COMPARISON.md
for the laptop measurements and evaluation limits. REPORT.md describes the
original 3B baseline. The recorded runtime was Ollama 0.40.13.

The application uses the database category descriptions, its own full suggestion
schema and a 700-token output limit. This benchmark uses category names and a
220-token limit, so its timings are not end-to-end application timings.
An authenticated live app check returned an Ollama suggestion routing a
projector fault to ICT Centre in 69.61 seconds on the same laptop.

Integration verification passed 11 intake tests, frontend type checking,
backend Ruff checks, and the HTTP sign-in page check. The application retained
the keyword fallback for model errors. Bangla and live photo intake remain
to be evaluated.
