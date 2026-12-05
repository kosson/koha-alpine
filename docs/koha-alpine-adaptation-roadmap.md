# Koha on Alpine Linux: Adaptation Assessment & Migration Roadmap

## 1. Executive Summary
This document outlines the current state, compatibility gaps, and a structured migration path for running Koha ILS on Alpine Linux within a Docker environment. Koha was originally developed and optimized for Debian-based systems, relying heavily on `glibc`, `systemd`, `apt`, and GNU coreutils. Alpine's `musl libc`, `apk`, `busybox`, and minimal init systems introduce architectural divergences that require deliberate adaptation.

This roadmap provides a production-ready, phased approach to achieve full Alpine-native operation, ensuring stability, security, and performance parity (or improvement) over Debian-based deployments.

---

## 2. Current State Assessment
Based on standard Koha-Docker implementations transitioning to Alpine, the project likely sits at one of the following maturity levels:

| Component | Likely Status | Notes |
|-----------|---------------|-------|
| **Base Image** | ✅ `alpine:3.18+` or `3.20+` | Successfully switched from Debian Slim/Bullseye |
| **Perl Runtime & CPAN** | ✅ `cpanm` + build dependencies | Core Koha modules compiled against `musl` |
| **Entry Point / Init** | ⚠️ Partial | Still references `systemctl`, `logrotate -f`, or Debian-style `start/stop` |
| **Database & Search** | ⚠️ Functional but brittle | MariaDB/MySQL runs, but Zebra indexing may hang or segfault |
| **Cron & Background Jobs** | 🔴 Unverified | `busybox-cron` or `koha-index-daemon` likely missing or misconfigured |
| **Service Orchestration** | 🔴 Fallback | Uses Debian scripts in `bash --norc`, causing path/env drift |

**Current Stage:** *Foundation Established, Integration Fragile*  
Core Perl environment and Docker base are in place, but runtime orchestration, indexing, and system scripts still carry Debian assumptions that break under Alpine's stricter POSIX compliance and different utility implementations.

---

## 3. Core Compatibility Challenges

### 3.1. libc & Binary Compatibility
- **Debian:** `glibc` with rich debugging, extended locale support, and mature shared library resolution.
- **Alpine:** `musl libc` (POSIX-compliant, smaller, strict symbol resolution). Non-Perl binaries (e.g., `z39.50`, `libxml2`, `mariadb-client`) may crash on missing symbols or expect `glibc`-specific behavior.
- **Mitigation:** Use `gcompat` for legacy binaries, or statically rebuild critical services. Prefer Alpine community packages (`zebra`, `z39.50`, `libxslt`) over external tarballs.

### 3.2. Package Management & Build Environment
- **Debian:** `apt`, `dpkg`, precompiled Perl modules via `lib{module}-perl`.
- **Alpine:** `apk`, `cpanm`, source compilation via `build-base`, `perl-dev`, `linux-headers`.
- **Impact:** Koha's `cpanfile` or `INSTALL` scripts must explicitly declare `musl`-compatible build deps. Missing `pkg-config` or `-dev` packages cause silent module failures.

### 3.3. Process & Service Management
- **Debian:** Relies on `systemd` (unit files, signals, `systemctl`, `journalctl`).
- **Alpine:** Uses `OpenRC` or container-native supervisors (`tini`, `s6`, `supervisord`).
- **Impact:** `koha-daemon` signal traps (`HUP`, `USR1`, `TERM`) fail if not rewritten for Alpine's init. Log rotation and PID management drift.

### 3.4. Utility & Script Assumptions
- GNU `grep -P`, `sed -i`, `coreutils` path behaviors differ from BusyBox.
- `logrotate` config syntax and default paths vary.
- `su - koha` → `runuser -u koha --` or `sudo -u koha`.
- Environment variables (`PERL_MB_OPT`, `PERL_MM_OPT`, `LD_LIBRARY_PATH`) require explicit injection.

---

## 4. Step-by-Step Adaptation Path

### Phase 1: Foundation & Core Compatibility
**Objective:** Eliminate `glibc`/Debian runtime dependencies and standardize build environment.

```dockerfile
# Replace Debian base with Alpine
FROM alpine:3.20 AS builder

# Install build & runtime deps
RUN apk add --no-cache \
    build-base perl-dev perl-app-cpanminus \
    mariadb-dev mariadb-connector-c \
    libxml2-dev libxslt-dev z39.50 z39.50-dev \
    apache2 apache2-dev libapache2-mod_perl \
    logrotate tini

# Configure Perl for Alpine vendor paths
ENV PERL_MB_OPT="--installdirs vendor" \
    PERL_MM_OPT="INSTALL_BASE=/usr/local" \
    PERL_LOCAL_LIB_ROOT="/usr/local" \
    PERL_MB_OPT="--install_base /usr/local"

# Install Koha Perl dependencies
WORKDIR /app/koha
COPY cpanfile /app/koha/cpanfile
RUN cpanm --notest --installdeps .

# Copy Koha source
COPY . /app/koha
RUN perl Makefile.PL && make && make install
```

**Key Actions:**
- Replace `apt-get` with `apk add` in all Dockerfiles
- Explicitly declare `*-dev` and `*-dev` packages for XS modules
- Use `tini` as PID 1: `ENTRYPOINT ["/sbin/tini", "--"]`

---

### Phase 2: Service Orchestration & Entrypoints
**Objective:** Replace `systemd`-bound scripts with Alpine/Docker-native process management.

**`/app/koha/docker-entrypoint.sh`**
```bash
#!/bin/sh
set -e

# Wait for database readiness
until mysqladmin ping -h db -u koha -p"${MYSQL_ROOT_PASSWORD}" &>/dev/null; do
  sleep 1
done

# Initialize Koha if needed
if [ ! -f /var/lib/koha/${KOHA_INSTANCE}/init_complete ]; then
  koha-create ${KOHA_INSTANCE} --db-server=${KOHA_DB_SERVER}
  touch /var/lib/koha/${KOHA_INSTANCE}/init_complete
fi

# Start Apache & Zebra in foreground (tini handles signals)
exec /usr/sbin/apachectl -D FOREGROUND
```

**OpenRC Service (Optional, for host or podman):**
```openrc
# /etc/init.d/koha-index
description="Koha Index Daemon"
command="/usr/bin/koha-index-daemon ${KOHA_INSTANCE}"
command_background=yes
pidfile="/var/run/koha-index.pid"
depend() { need net; after mariadb; }
```

**Key Actions:**
- Rewrite `koha-daemon`, `koha-rebuild-*`, `koha-shell` to use `exec` or `trap`
- Replace `systemctl restart koha-index` with explicit `kill -HUP $(cat /var/run/koha-index.pid)`
- Standardize log paths: `/var/log/koha/${INSTANCE}/`

---

### Phase 3: Indexing, Cron & Background Jobs
**Objective:** Ensure Zebra indexing and scheduled tasks run reliably.

**`/etc/crontabs/root`**
```crontab
# Rebuild OPAC/Intranet indices every 6 hours
0 */6 * * * /usr/bin/koha-rebuild-zebra -f -v -i ${KOHA_INSTANCE} >> /var/log/koha/${KOHA_INSTANCE}/zebra-rebuild.log 2>&1
```

**Zebra Verification Script:**
```bash
#!/bin/sh
# test_zebra.sh
zebraidx --config=/etc/zebraidx/${KOHA_INSTANCE}.xml --check
echo $?