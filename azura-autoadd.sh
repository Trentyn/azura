#!/bin/bash

API="http://localhost:6010"
KEY="${AZURA_API_KEY:?Error: AZURA_API_KEY is not set}"
STATION=1
PLAYLIST=2

FILES=$(docker exec azuracast curl -s "$API/api/station/$STATION/files" \
  -H "X-API-Key: $KEY")

echo "$FILES" | python3 -c "
import json,sys,subprocess

data=json.load(sys.stdin)
for f in data:
    playlist_ids = [p['id'] for p in f.get('playlists', [])]
    if $PLAYLIST not in playlist_ids:
        fid = f['id']
        cmd = ['docker', 'exec', 'azuracast', 'curl', '-s', '-X', 'PUT',
               f'$API/api/station/$STATION/file/{fid}',
               '-H', 'X-API-Key: $KEY',
               '-H', 'Content-Type: application/json',
               '-d', json.dumps({'playlists': [{'id': $PLAYLIST}]})]
        subprocess.run(cmd)
        print(f'Added file {fid} to playlist')
"
