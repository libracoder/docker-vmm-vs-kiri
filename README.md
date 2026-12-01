<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo/kiri-horizontal-dark.svg">
    <img src="brand/logo/kiri-horizontal-light.svg" alt="Kiri" width="200">
  </picture>
</p>

# Docker VMM vs Kiri

Docker Desktop 4.101 made **Docker VMM**, Docker's own virtual machine manager,
generally available. This repo measures it against **Kiri** and against Docker
Desktop's previous Mac backend, **Apple Virtualization**, on the same Mac with
the same resources. One command runs everything, and anyone can repeat it.

## Results: Apple M2 Max, 1 December 2026

Kiri 0.3.0-rc.3, Docker Desktop 4.101.0, every engine at 2 CPUs and 8 GB, full run.

| | |
|---|---|
| Kiri vs Docker VMM, overall | **2.9x faster** (15 of 17 tests) |
| Kiri vs Apple Virtualization, overall | **3.5x faster** |
| Docker VMM vs Apple Virtualization | **1.21x faster** |

| Test | Kiri | Docker VMM | Apple Virt. | Kiri vs Docker VMM |
|---|---:|---:|---:|---|
| `docker run --rm alpine true` | 50.7 ms | 112 ms | 136 ms | Kiri 2.2x faster |
| `docker exec` | 14.6 ms | 33.8 ms | 34.8 ms | Kiri 2.3x faster |
| stdout, container to host | 205 MB/s | 145 MB/s | 130 MB/s | Kiri 1.4x faster |
| stdin, host to container | 112 MB/s | 101 MB/s | 104 MB/s | Kiri 1.1x faster |
| build, 3 uncached layers | 495 ms | 333 ms | 375 ms | **Docker VMM 1.5x faster** |
| pull, image already present | 251 ms | 755 ms | 744 ms | Kiri 3.0x faster |
| parallel starts | 37.9 /s | 17.6 /s | 14.4 /s | Kiri 2.2x faster |
| API create, start, wait, delete | 4.2 ms | 65.2 ms | 89.8 ms | Kiri 15x faster |
| API exec | 0.7 ms | 16.3 ms | 15.6 ms | Kiri 22x faster |
| bind-mount write (fsync) | 1,481 MB/s | 1,895 MB/s | 1,475 MB/s | **Docker VMM 1.3x faster** |
| bind-mount read | 14,532 MB/s | 3,407 MB/s | 2,525 MB/s | Kiri 4.3x faster |
| named-volume write (fsync) | 2,058 MB/s | 822 MB/s | 1,946 MB/s | Kiri 2.5x faster |
| named-volume read | 18,956 MB/s | 6,487 MB/s | 6,104 MB/s | Kiri 2.9x faster |
| published port, iperf3, 1 stream | 35.4 Gbit/s | 6.5 Gbit/s | 1.6 Gbit/s | Kiri 5.5x faster |
| published port, iperf3, 4 streams | 45.3 Gbit/s | 5.4 Gbit/s | 1.8 Gbit/s | Kiri 8.3x faster |
| new HTTP connections | 1,887 /s | 1,416 /s | 1,395 /s | Kiri 1.3x faster |
| start 20 containers | 18.4 /s | 4.4 /s | 4.1 /s | Kiri 4.2x faster |

Full write-up: [PDF](results/2026-12-01-m2-max/kiri-vs-docker-vmm-m2-max-2026-12-01.pdf) ·
[report.md](results/2026-12-01-m2-max/report.md)

Docker VMM is a real step up from Apple Virtualization (faster starts, 3–4x the
network throughput, faster bind mounts), with one step back: named-volume
writes with fsync are 2.4x slower. It beats Kiri on the small build and on
bind-mount writes.

[Docker's announcement](https://www.docker.com/blog/announcing-docker-vmm-ga/) reports about 2x on file-heavy work such as
repository search and `git worktree`. This suite does not include those checks.

The bind-mount and volume *read* figures (several GB/s) come largely from the
guest's page cache, right after the file was written; they show how quickly
each engine serves cached file data, not disk speed.

## Run it yourself

You need an Apple silicon Mac with:

- [Kiri](https://runkiri.com), set up once with `kiri setup`
- Docker Desktop 4.101 or newer
- Python 3.9+
- `iperf3` (`brew install iperf3`) for the network throughput tests

```sh
git clone https://github.com/libracoder/docker-vmm-vs-kiri.git
cd docker-vmm-vs-kiri
./run.sh            # full run, about 30 minutes
./run.sh --quick    # short run, about 5 minutes, to try it out
```

`run.sh`:

1. checks the Mac, Kiri and Docker Desktop
2. reads Kiri's CPUs and memory and gives Docker Desktop the same, checking
   CPUs and memory with `docker info` before each Docker Desktop run
3. runs the suite on Kiri, then on Docker Desktop with Apple Virtualization,
   then on Docker Desktop with Docker VMM
4. puts Docker Desktop's backend, CPUs and memory back the way they were,
   also after a failure or Ctrl-C, and stops Docker Desktop again if it was
   not running before
5. writes `results/<time>/report.md` with the table and the overall figures

Docker Desktop is switched through its own settings API, the same call its
Settings page makes. The suite removes the containers, volumes and images it
created; the three test images pulled before each run stay in place.

Images come through `mirror.gcr.io` so a full run stays clear of Docker Hub's
anonymous pull limit. To use another registry or mirror:
`REGISTRY=docker.io ./run.sh`.

## Fair-run rules

- One engine measured at a time, on the same Mac; the other engine stays
  idle, with nothing running inside it. `run.sh` warns when it finds running
  containers. The order is fixed (Kiri first).
- Identical CPUs and memory for every engine.
- The same images, already present before each run.
- Compare medians. Differences under 10% count as level: that is within
  run-to-run noise, and `compare.py` reports them as "level".
- Quick runs use tiny samples and are for trying the script, not for
  publishing.

## What each test measures

| Test | What it does |
|---|---|
| `run`, `exec` | Time to start a throwaway container, and to exec into a running one |
| stdout, stdin | Stream 200 MiB out of and into a container through the CLI |
| build | Uncached build of a 3-layer Dockerfile |
| pull | `docker pull` of an image that is already present |
| parallel starts | Containers started per second, several at once |
| API | Create, start, wait and delete, and exec, straight over the Docker API socket |
| bind mount, volume | 1 GiB written with `fsync`, then read back |
| iperf3 | Throughput through a published port, 1 and 4 streams |
| HTTP connections | New connections per second to nginx on a published port |
| density | Containers started per second while starting 20 |

The suite is [kiri-bench](https://github.com/libracoder/kiri-bench) 1.1.0,
copied here as `bench.py` with two changes: the `REGISTRY` setting for images,
and `alpine` pinned to `alpine:3.21` so every engine runs the same image.

## Licence

Apache 2.0
