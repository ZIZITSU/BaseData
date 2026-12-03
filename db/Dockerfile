# PostgreSQL 16 with pgTAP (unit tests) and pg_prove (test runner).
# Used by docker-compose for local development and by CI.
FROM postgres:16

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      postgresql-16-pgtap \
      libtap-parser-sourcehandler-pgtap-perl \
 && rm -rf /var/lib/apt/lists/*

# Scripts and SQL are mounted at /db by docker-compose (see ../docker-compose.yml).
