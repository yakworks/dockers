#!/bin/bash

# accept either SA_PASSWORD or MSSQL_SA_PASSWORD (newer images use MSSQL_SA_PASSWORD)
export SA_PASSWORD="${SA_PASSWORD:-$MSSQL_SA_PASSWORD}"

# wait for database to start...
for i in {150..0}; do
  # ODBC Driver 18 enforces TLS by default; -C trusts the server cert.
  if sqlcmd -C -U SA -P "$SA_PASSWORD" -Q 'SELECT 1;' &> /dev/null; then
    echo "$0: SQL Server started"
    break
  fi
  echo "$0: Waiting for SQL Server startup..."
  sleep 2
done

#sleep another 5 seconds to give it a chance
sleep 5

echo "$0: RUNNING FILES IN docker-entrypoint-initdb.d"
for f in /docker-entrypoint-initdb.d/*; do
  case "$f" in
    *.sh)     echo "$0: running $f"; . "$f" ;;
    *.bak)
        #remove path
        BAKFILE=$(basename "$f")
        #remove .bak ext
        DBNAME="${BAKFILE%.bak}"
        echo "$0: RESTORING $BAKFILE"

        # Build a MOVE clause for every file in the backup, using the real logical names
        # from RESTORE FILELISTONLY (names differ between backups, e.g. after a version upgrade).
        # First data file -> <db>.mdf, other data files -> <db>_N.ndf, log -> <db>_log.ldf
        FILELIST=$(sqlcmd -C -U sa -P "$SA_PASSWORD" -h -1 -W -s "|" -Q "RESTORE FILELISTONLY FROM DISK = '$f'" 2>&1)
        MOVES=$(echo "$FILELIST" | awk -F'|' -v db="$DBNAME" -v q="'" '
          NF > 3 && ($3 == "D" || $3 == "L") {
            if ($3 == "D") { d++; tgt = (d == 1) ? db ".mdf" : db "_" d ".ndf" }
            else           { l++; tgt = (l == 1) ? db "_log.ldf" : db "_log" l ".ldf" }
            printf "%sMOVE %s%s%s TO %s/var/opt/mssql/data/%s%s", sep, q, $1, q, q, tgt, q; sep = ", "
          }')
        if [ -z "$MOVES" ]; then
            echo "$0: could not read file list from $BAKFILE:"; echo "$FILELIST"
            continue
        fi

        RST="RESTORE DATABASE [$DBNAME] FROM DISK = '$f' "
        RST+="WITH REPLACE, FILE = 1, NOUNLOAD, STATS = 5, $MOVES"

        echo "$0: $RST"
        sqlcmd -C -U sa -P "$SA_PASSWORD" -Q "$RST" ;;
    *.sql)    echo "$0: running $f"; sqlcmd -C -U SA -P "$SA_PASSWORD" -X -i "$f"; echo ;;
    *.sql.gz) echo "$0: running $f"; gunzip "$f"; sqlcmd -C -U SA -P "$SA_PASSWORD" -X -i "${f%.gz}"; echo ;;
    *)        echo "$0: ignoring $f" ;;
  esac
  echo
done

echo "$0: SQL Server Database ready, listing .."
sqlcmd -C -U SA -P "$SA_PASSWORD" -Q 'SELECT Name FROM sys.Databases'
