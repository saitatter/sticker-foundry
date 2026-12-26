# Server deployment

Databases from 2.0.0 are upgraded in place when the server starts. Installations from version 1 need a new PostgreSQL database and storage; do not attach their database. Initialization refuses unrelated schemas without changing them. Keep existing backups independently.

Copy `.env.production.example` to `.env`. Set strong distinct PostgreSQL/JWT secrets, public HTTPS URLs, explicit CORS origins and registration policy. Configure SMTP for password reset. Named volumes persist PostgreSQL, Redis and media. The production overlay refuses to start without `POSTGRES_PASSWORD`; a database first created with the old default keeps it until you change it inside PostgreSQL.

The media worker removes finished jobs and cached export archives after a week, and expired or revoked sessions and reset links after a day. Audit entries stay until an administrator runs the cleanup.

```sh
docker compose -f docker-compose.yml -f docker-compose.production.yml up -d --build
```

Add `-f docker-compose.ai.yml` for CPU AI removal. The first AI request may download model weights into persistent storage. Threshold removal needs no download.

The People cutout uses `birefnet-lite-512` (about 190 MB download, about 2 GB peak memory per photo). The file comes from the [studioludens export](https://huggingface.co/studioludens/birefnet-lite-512) of BiRefNet lite, pinned by revision and checksum. For finer edges on a server with at least 10 GB to spare, set `PERSON_CUTOUT_COMMAND=python -m foundry.remove_background birefnet-general-lite {input} {output}`. If the model fails or runs out of memory, general background removal is used, unless the user chose which people to keep. Choosing people uses RF-DETR Seg Nano (about 120 MB download), from the [Younicorn export](https://huggingface.co/Younicorn/rf-detr-seg-nano-ONNX) of Roboflow's model, pinned by revision and checksum; set `PERSON_DETECT_COMMAND` to change it. The AI option runs each model on 4 processor threads; set `OMP_NUM_THREADS` to the number of cores to spare if the server has fewer or more.

Ports bind to loopback. Put an HTTPS reverse proxy before the web port; web proxies `/api` to FastAPI. Keep PostgreSQL and Redis private. All workers must share the API image version and storage configuration.

For published images set `STICKER_FOUNDRY_VERSION` to an exact release and add `-f docker-compose.ghcr.yml`. Server archives include source inputs for Docker builds.

Check `/api/health/ready` through the public origin. Back up PostgreSQL and media consistently before upgrading, because the server migrates the schema when it starts; preserve `.env` securely. Restore into an isolated instance first and verify exports and permissions. Never run disposable acceptance tests against production.
