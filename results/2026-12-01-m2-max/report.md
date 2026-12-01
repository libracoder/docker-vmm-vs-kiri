# Kiri vs Docker Desktop: results

Host: Darwin 25.6.0 arm64, 12 host CPUs. Runs: 30 latency samples, 5 I/O samples, 1024 MiB storage writes. Medians shown.

| Test | Kiri | Apple Virtualization | Docker VMM | Kiri vs Apple Virtualization | Kiri vs Docker VMM |
|---|---:|---:|---:|---|---|
| `docker run --rm alpine true` | 50.7 ms | 135.8 ms | 112.0 ms | Kiri 2.7x faster | **Kiri 2.2x faster** |
| `docker exec` into a running container | 14.6 ms | 34.8 ms | 33.8 ms | Kiri 2.4x faster | **Kiri 2.3x faster** |
| stdout, container to host | 205 MB/s | 130 MB/s | 145 MB/s | Kiri 1.6x faster | **Kiri 1.4x faster** |
| stdin, host to container | 112 MB/s | 104 MB/s | 101 MB/s | Kiri 1.1x faster | **Kiri 1.1x faster** |
| build, 3 uncached layers | 495.4 ms | 374.7 ms | 332.7 ms | Kiri 1.3x slower | **Kiri 1.5x slower** |
| pull, image already present | 250.6 ms | 743.6 ms | 755.4 ms | Kiri 3.0x faster | **Kiri 3.0x faster** |
| parallel starts | 37.9 containers/s | 14.4 containers/s | 17.6 containers/s | Kiri 2.6x faster | **Kiri 2.2x faster** |
| API create, start, wait, delete | 4.2 ms | 89.8 ms | 65.2 ms | Kiri 21.1x faster | **Kiri 15.4x faster** |
| API exec | 0.7 ms | 15.6 ms | 16.3 ms | Kiri 21.2x faster | **Kiri 22.2x faster** |
| bind-mount write (fsync) | 1,481 MB/s | 1,475 MB/s | 1,895 MB/s | level | **Kiri 1.3x slower** |
| bind-mount read | 14,532 MB/s | 2,525 MB/s | 3,407 MB/s | Kiri 5.8x faster | **Kiri 4.3x faster** |
| named-volume write (fsync) | 2,058 MB/s | 1,946 MB/s | 822 MB/s | Kiri 1.1x faster | **Kiri 2.5x faster** |
| named-volume read | 18,956 MB/s | 6,104 MB/s | 6,487 MB/s | Kiri 3.1x faster | **Kiri 2.9x faster** |
| published port, iperf3, 1 stream | 35.4 Gbit/s | 1.6 Gbit/s | 6.5 Gbit/s | Kiri 22.7x faster | **Kiri 5.5x faster** |
| published port, iperf3, 4 streams | 45.3 Gbit/s | 1.8 Gbit/s | 5.4 Gbit/s | Kiri 25.0x faster | **Kiri 8.3x faster** |
| new HTTP connections | 1,887 requests/s | 1,395 requests/s | 1,416 requests/s | Kiri 1.4x faster | **Kiri 1.3x faster** |
| start 20 containers | 18.4 containers/s | 4.1 containers/s | 4.4 containers/s | Kiri 4.5x faster | **Kiri 4.2x faster** |

## Overall (geometric mean of the per-test ratios)

- Kiri vs Docker VMM: **2.9x** (15 of 17 tests won by Kiri, 2 by Docker VMM)
- Kiri vs Apple Virtualization: **3.5x**
- Docker VMM vs Apple Virtualization: **1.21x**

