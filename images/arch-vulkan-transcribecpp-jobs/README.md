# transcribe.cpp job images

Speech recognition and speaker diarization as small HTTP job services:
[capstan](https://github.com/xangelix/capstan)
(a generic job server whose only state is an S3 bucket) running
[transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) through
the two runners in [runner/](runner/).

This image is capstan, the two runners and ffmpeg, on
`arch-vulkan-transcribecpp` (transcribe.cpp with Vulkan and every CPU tier).
`JOB_COMMAND` picks the service:

| `JOB_COMMAND` | Service | Default model |
|---|---|---|
| `/usr/local/bin/asr` | speech recognition | [Cohere Transcribe 2.0](https://huggingface.co/CohereLabs/cohere-transcribe-2.0), 2B, Q8_0 (Apache-2.0) |
| `/usr/local/bin/diarize` | who speaks when | [Nemotron 3 Diarization](https://huggingface.co/nvidia/Nemotron-3-Diarization), Q8_0 (OpenMDW-1.1) |

Both run as persistent workers (`JOB_MODE=worker`): each worker loads its
model once, at startup, and keeps the weights in GPU memory, so a job pays
only for its own audio. A runner downloads its default model on first start
into `/models`, pinned to a Hugging Face commit and verified against its
SHA-256; mount a volume there.

## Run

```sh
podman run -d --name asr -p 8081:8080 -e JOB_COMMAND=/usr/local/bin/asr \
  --device /dev/dri --group-add keep-groups \
  -v asr-models:/models -v asr-scratch:/scratch \
  -e API_KEYS=myapp:change-me-0123456789abcdef \
  -e S3_ENDPOINT=https://<account>.r2.cloudflarestorage.com -e S3_BUCKET=asr-jobs \
  -e S3_ACCESS_KEY=… -e S3_SECRET_KEY=… -e S3_REGION=auto \
  -e INSTANCE_ID=gpu-1 -e MAX_CONCURRENT_JOBS=2 \
  ghcr.io/xangelix/arch-vulkan-transcribecpp-jobs:latest
```

The container needs the GPU's render node (`/dev/dri`) and permission to
use it (the host's `render` group: `--group-add keep-groups` with rootless
podman, or `--group-add <gid>`). Without a GPU it falls back to the CPU.
The server listens on 8080 with no TLS; put a reverse proxy in front. For a
container healthcheck, run `/usr/local/bin/capstan healthcheck` (exit 0
when the server answers).
All of capstan's settings apply (`API_KEYS`, `S3_*`, `INSTANCE_ID`,
`MAX_CONCURRENT_JOBS`, `INPUT_ALLOW_PRIVATE`, …), plus:

| Variable | Default | |
|---|---|---|
| `DEVICE` | `auto` | `auto`, `vulkan` or `cpu`. |
| `JOB_COMMAND` | unset (required) | `/usr/local/bin/asr` or `/usr/local/bin/diarize`. |
| `MODEL_URL` / `MODEL_SHA256` | the runner's default | Another model to download into `MODEL_CACHE_DIR`, and its checksum. |
| `MODEL_CACHE_DIR` | `/models` | |
| `MODEL_PATH` | unset | Use this local file instead of downloading. |
| `MAX_CONCURRENT_JOBS` | `2` | Workers, each holding its own copy of the weights (asr ~2.5 GB each). |

## Use

Submit a job with an input URL (any audio or video ffmpeg reads; only the
first audio stream is used), long-poll it, then download the result:

```sh
AUDIO=$(aws s3 presign s3://my-bucket/talk.flac --expires-in 86400)
curl -s -H "Authorization: Bearer $KEY" -H "Idempotency-Key: talk:asr:1" \
  -d "{\"params\": {\"language\": \"en\"}, \"inputs\": [{\"name\": \"audio.flac\", \"url\": \"$AUDIO\"}]}" \
  localhost:8081/jobs
curl -s -H "Authorization: Bearer $KEY" "localhost:8081/jobs/gpu-1.7c0f…?wait=60"
```

Send audio rather than a whole video when you can (16 kHz mono FLAC is
about 56 MB per hour).

### `asr`: params and `transcript.json`

`{"input": "audio.flac", "language": "en", "style": "verbatim", "timestamps": "word"}`,
all optional. `input` picks an input when there are several; `language` is
an ISO code the model supports (en fr de it es pt el nl pl zh ja ko vi ar),
detected when omitted; `style` is `verbatim` (keeps fillers) or `clean`;
`timestamps` is `word` (default), `segment` or `none`. Unknown fields are an
error.

```json
{
  "schema": "asr.v1",
  "model": {"arch": "cohere_v2", "variant": "cohere-transcribe-2.0", "backend": "Vulkan0"},
  "language": "en",
  "duration_ms": 602491,
  "text": "Freedom and culture merely civil, …",
  "segments": [{"start_ms": 0, "end_ms": 29840, "text": "…"}],
  "words": [{"start_ms": 0, "end_ms": 290, "text": "Freedom"}]
}
```

Segments are the model's own pieces (long audio is split at quiet points
into pieces of at most 35 s), not subtitle lines.

### `diarize`: params and `diarization.json`

`{"input": "audio.flac"}`, optional.

```json
{
  "schema": "diarization.v1",
  "model": {"arch": "nemotron3_diar", "variant": "Nemotron-3-Diarization", "backend": "Vulkan0"},
  "duration_ms": 602491,
  "speakers": 4,
  "turns": [{"start_ms": 0, "end_ms": 1850, "speaker": 1}]
}
```

Turns are in time order; speakers are numbered 1, 2, … in order of first
appearance, and turns of different speakers may overlap. A speaker-labelled
transcript is the caller's join: give each word the speaker whose turn
overlaps it most.

### Failures

A failed job's `error` says why: `language "xx" is not supported by this
model (supported: …)`, `the input has no audio stream`, `params: unknown
field "langauge"`, or `fetching input audio.flac (https://…/talk.flac): HTTP
403 Forbidden` for an expired link.

## Sizing

Measured on an 8 GB AMD Radeon RX Vega (Vulkan, RADV):

| | GPU memory per worker | Speed |
|---|---|---|
| asr | ~2.5 GB | ~60x real time alone; two workers ~76x combined |
| diarization | ~0.15 GB | ~500x real time |

An 11-second clip takes ~0.35 s from submit to downloaded result with warm
workers (~1.4 s when each job loads the model itself). Two asr and two
diarization workers on one 8 GB GPU hold 4.7 GB and peak at 5.3 GB.

## Developing the runners

```sh
cd runner
git clone https://github.com/handy-computer/transcribe.cpp   # the binding and library
cargo build --release --features vulkan                       # needs cmake, glslc, vulkan + spirv headers
```

Point a local capstan at them: `JOB_COMMAND=runner/target/release/asr
JOB_MODE=worker MODEL_PATH=…/cohere-transcribe-2.0-Q8_0.gguf`. A runner also
works as a plain one-process-per-job command (`JOB_MODE=oneshot`). In the
image, the runners build against the base image's install
(`TRANSCRIBE_DIR=/opt/transcribe`) and the binding from the same commit.
