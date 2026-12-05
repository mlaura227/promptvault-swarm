# PromptVault

**Konténerizált LLM prompt nyilvántartó alkalmazás Docker Swarm környezetben**

[Forráskód](https://github.com/mlaura227/promptvault-swarm) · [CI futások](https://github.com/mlaura227/promptvault-swarm/actions) · [Container images](https://github.com/mlaura227?tab=packages)

## 1. Az alkalmazás célja

A PromptVault újrafelhasználható, nagy nyelvi modellekhez (LLM) szánt promptok központi nyilvántartását biztosító webalkalmazás. A projekt elsődleges célja egy többrétegű alkalmazás konténerizációjának, Docker Swarm alapú telepítésének, skálázásának, automatikus helyreállításának és internetes elérhetőségének bemutatása.

A felületen különöbő promptok hozhatóak létre, melyek kategorizálhatóak, kereshetőek, másolhatóak és megerősítést követően törölhetőek is. A rekordok névvel, kategóriával, verziószámmal, tartalommal és létrehozási időponttal rendelkeznek. A **Swarm Runtime** komponens a válaszadó backend azonosítóját és az oldal munkamenetében megfigyelt különböző instance-okat jeleníti meg. Az alkalmazás nem futtat nyelvi modellt, nem igényel API kulcsokat és kizárólag szintetikus, demonstrációra szánt adatokkal használatos.

## 2. Architektúra

```mermaid
flowchart TD
    U[Felhasználó / böngésző] -->|HTTPS| C[Cloudflare Edge]
    C <-->|Titkosított HTTP/2 tunnel| T[cloudflared - Windows host]
    T -->|HTTP 127.0.0.1:18080| F
    subgraph S[Docker Swarm - egy manager node]
        subgraph W[web overlay]
            F[Frontend - Nginx<br/>1 replika, port 80]
            V[Backend service VIP]
            F -->|backend:8000| V
        end
        V --> B1[FastAPI - replika 1]
        V --> B2[FastAPI - replika 2]
        subgraph D[data overlay - internal]
            DB[PostgreSQL - 1 replika]
        end
        B1 -->|db:5432| DB
        B2 -->|db:5432| DB
        DB --> P[(promptvault_db_data)]
        SEC[Docker secret] -.-> B1
        SEC -.-> B2
        SEC -.-> DB
        CFG[Docker config - init.sql] -.-> DB
    end
```

A backend mindkét overlay hálózathoz csatlakozik; a frontend csak a `web`, az adatbázis csak a `data` hálózathoz. Az ábra logikai kapcsolatokat mutat, a Swarm routing mesh külön `ingress` hálózatot is használ.

| Szolgáltatás | Technológia | Replikák | Feladat |
| --- | --- | ---: | --- |
| `promptvault_frontend` | Nginx 1.28.0-alpine, HTML, CSS, JavaScript | 1 | Statikus felület, reverse proxy, publikus belépési pont |
| `promptvault_backend` | Python 3.13.18, uv 0.13.9, FastAPI, Psycopg 3 | 2 | REST API, validáció, adatbázis-műveletek |
| `promptvault_db` | PostgreSQL 17.6-alpine | 1 | Tartós adattárolás |

A stack négy alkalmazáskonténert futtat egyetlen manager node-on. A backend állapotmentes, a Swarm VIP szolgáltatáscímen keresztül osztja el a kapcsolatokat a replikák között. A szolgáltatások nevekkel kommunikálnak, nem rögzített IP-címekkel. Kizárólag a frontend `18080:80` portja publikált; az API az Nginx `/api/` útvonalán érhető el. A backend és az adatbázis portja nincs közvetlenül publikálva.

A `promptvault_db_data` lokális named volume megőrzi az adatokat a konténer cseréjekor. A node `promptvault_db=true` címkéje biztosítja, hogy az adatbázis a kijelölt tárolási node-on fusson. A `database/init.sql` Docker configként kerül az adatbázisba, és üres adatkönyvtár első inicializálásakor fut le. A jelszót külső Docker secret adja át a backendnek és az adatbázisnak; a frontend nem kap adatbázis-hitelesítő adatot. A szolgáltatások healthcheckkel és újraindítási szabállyal rendelkeznek. A backend nem root felhasználóként (UID 10001) fut.

### REST API

| Metódus | Útvonal | Funkció |
| --- | --- | --- |
| GET | `/api/prompts` | Promptok listázása |
| POST | `/api/prompts` | Új prompt mentése (201) |
| DELETE | `/api/prompts/{prompt_id}` | Törlés (204), nem létező rekord esetén 404 |
| GET | `/api/health` | Liveness: az API működik |
| GET | `/api/ready` | Readiness: az adatbázis elérhető (hiba esetén 503) |
| GET | `/api/instance` | Válaszadó konténer hostname-ja |

## 3. Előfeltételek

A parancsok Windows PowerShell környezethez készültek, a repository gyökérkönyvtárából futtatandók.

- Git és Docker Desktop működő Linux engine-nel, WSL 2 háttérrel. A fejlesztés során Docker 29.9.3 verzió került alkalmazásra.
- Lokális Python-fejlesztéshez és teszteléshez uv (0.13.9), Python 3.13; a verziót a `.python-version`, a függőségeket a `pyproject.toml` és `uv.lock` rögzíti.
- Cloudflared a publikus HTTPS-eléréshez.
- Internetkapcsolat a konténerképek letöltéséhez, illetve a tunnelhez. A publikus GHCR image-ek letöltéséhez nem szükséges GitHub-hitelesítés.
- A 18080-as hostport legyen szabad.

```powershell
git clone https://github.com/mlaura227/promptvault-swarm.git
cd promptvault-swarm
docker version
uv --version
uv python install 3.13
uv sync --locked
```

A már elkészült konténerképek telepítéséhez a lokális Python és uv nem szükséges.

## 4. Build és image registry

Két saját Dockerfile készíti az alkalmazás image-eit. A backend buildje a lockfile alapján, `uv sync --locked --no-dev` használatával telepíti a futtatási függőségeket. A frontend buildjéhez nem szükséges Node.js vagy npm.

```powershell
docker build -f backend/Dockerfile -t promptvault-backend:0.1.0 .
docker build -t promptvault-frontend:0.1.0 frontend
docker images
```

A GitHub Actions a `main` branch sikeres ellenőrzése után a GHCR-be publikálja a két image-et a teljes Git commit SHA-val címkézve. A végleges telepítés a `stack.yml` fájlban rögzített image-hivatkozásokat használja, nem a `latest` taget. A `docker stack deploy` nem buildel image-et.

## 5. Docker Swarm telepítés

### 5.1. Manager és secret előkészítése

```powershell
if ((docker info --format '{{.Swarm.LocalNodeState}}') -eq 'inactive') {
    docker swarm init
}
docker node ls
$nodeId = (docker info --format '{{.Swarm.NodeID}}').Trim()
docker node update --label-add promptvault_db=true $nodeId
```

Új telepítéshez hozzuk létre a jelszót tartalmazó secretet. Meglévő telepítésnél a secretet és a hozzá tartozó adatbázis-volume-ot meg kell őrizni.

```powershell
if (-not (docker secret ls --filter name=promptvault_db_password -q)) {
    $password = [guid]::NewGuid().ToString('N')
    $password | docker secret create promptvault_db_password -
    Remove-Variable password
}
docker secret ls
```

### 5.2. Stack indítása

```powershell
docker stack config -c stack.yml
docker stack deploy -c stack.yml promptvault
docker stack services promptvault
docker stack ps promptvault
```

A Swarm szükség esetén letölti a stackfájlban megadott registry image-eket. A telepítés akkor kész, amikor a frontend és az adatbázis `1/1`, a backend `2/2` replikával fut, és az API readiness ellenőrzése sikeres.

```powershell
Invoke-RestMethod http://localhost:18080/api/health
Invoke-RestMethod http://localhost:18080/api/ready
docker network ls --filter driver=overlay
docker volume ls --filter name=promptvault_db_data
```

Lokális felület: [http://localhost:18080](http://localhost:18080).

Új alkalmazásverzióhoz a sikeresen publikált commit image-tagjeit kell átvezetni a `stack.yml` két alkalmazásszolgáltatásánál, majd ismét futtatni a `docker stack deploy` parancsot. A meglévő adatbázis-volume és secret változatlanul megőrzendő.

### 5.3. Docker Swarm stack konfiguráció (stack.yml)

A teljes telepítési konfiguráció a repository gyökérkönyvtárában található [`stack.yml`](./stack.yml) fájlban érhető el. A YAML-konfiguráció deklaratív módon határozza meg a három együttműködő szolgáltatást, a konténerképek verzióit, a replikaszámokat, az overlay hálózatokat, a tartós adattárolást, a titokkezelést és az automatikus helyreállítási szabályokat.

```yaml
version: "3.8"

services:
  frontend:
    image: ghcr.io/mlaura227/promptvault-frontend:147dd40a5841c96ebbc8b3bc8e63700e919d0e8d
    ports:
      - target: 80
        published: 18080
        protocol: tcp
        mode: ingress
    networks: [web]
    deploy:
      replicas: 1
      restart_policy:
        condition: any
        delay: 5s

  backend:
    image: ghcr.io/mlaura227/promptvault-backend:147dd40a5841c96ebbc8b3bc8e63700e919d0e8d
    environment:
      DB_HOST: db
      DB_PORT: "5432"
      DB_NAME: promptvault
      DB_USER: promptvault
      DB_PASSWORD_FILE: /run/secrets/db_password
    secrets:
      - source: db_password
        target: db_password
        uid: "10001"
        gid: "10001"
        mode: 0400
    networks: [web, data]
    deploy:
      replicas: 2
      endpoint_mode: vip
      restart_policy:
        condition: any
        delay: 5s

  db:
    image: postgres:17.6-alpine
    environment:
      POSTGRES_DB: promptvault
      POSTGRES_USER: promptvault
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password
    secrets:
      - source: db_password
        target: db_password
    configs:
      - source: db_init
        target: /docker-entrypoint-initdb.d/init.sql
    volumes:
      - db_data:/var/lib/postgresql/data
    networks: [data]
    healthcheck:
      test: ["CMD", "pg_isready", "-U", "promptvault", "-d", "promptvault"]
      interval: 10s
      timeout: 3s
      retries: 5
      start_period: 30s
    deploy:
      replicas: 1
      placement:
        constraints: [node.labels.promptvault_db == true]
      update_config:
        order: stop-first
      restart_policy:
        condition: any
        delay: 5s

networks:
  web:
    driver: overlay
  data:
    driver: overlay
    internal: true

volumes:
  db_data:
    driver: local

configs:
  db_init:
    file: ./database/init.sql

secrets:
  db_password:
    external: true
    name: promptvault_db_password
```

A konfiguráció főbb elemei:

| Konfigurációs elem | Szerepe |
| --- | --- |
| `services` | A három együttműködő alkalmazásszolgáltatás definiálása |
| `image` | Verziórögzített, reprodukálható konténerképek |
| `ports` | Kizárólag a frontend portjának publikálása |
| `replicas` | A szolgáltatások kívánt példányszámának meghatározása |
| `endpoint_mode: vip` | Virtuális IP-címen alapuló szolgáltatáselérés és terheléselosztás |
| `restart_policy` | Kieső konténerek automatikus pótlása |
| `healthcheck` | Az adatbázis működőképességének ellenőrzése |
| `placement` | Az adatbázis kijelölt tárolási node-hoz rendelése |
| `update_config` | Az adatbázis frissítési sorrendjének meghatározása |
| `networks` | Overlay hálózatok és hálózati izoláció |
| `volumes` | Tartós PostgreSQL-adattárolás |
| `configs` | Az adatbázis-inicializáló SQL-fájl átadása |
| `secrets` | Az adatbázis-jelszó biztonságos átadása |

A frontend és a backend healthcheckjeit a saját Dockerfile-ok tartalmazzák, míg a PostgreSQL healthcheckje közvetlenül a stackfájlban szerepel. A konfiguráció nem tartalmaz tényleges jelszavakat vagy egyéb érzékeny hitelesítő adatokat.

## 6. Tesztelés

### 6.1. Python és kódminőség

```powershell
uv lock --check
uv run ruff check .
uv run ruff format --check .
uv run pytest --cov=backend --cov-report=term-missing
```

A 13 API-teszt helyettesített repositoryval ellenőrzi a létrehozást, listázást, törlést, hibás bemeneteket, readiness állapotot és instance endpointot. A lefedettséget a pytest-cov méri.

### 6.2. Konténerintegráció és CI

A `compose.smoke.yml` elkülönített, ideiglenes integrációs környezet, nem a végleges Swarm deployment. Lokális kipróbálásához előbb buildelni kell a 4. fejezet image-eit. A 18081-es alternatív porttal a futó Swarm mellett is tesztelhető.

```powershell
$env:SMOKE_DB_PASSWORD = [guid]::NewGuid().ToString('N')
$env:SMOKE_PORT = '18081'
docker compose -f compose.smoke.yml up -d
Invoke-RestMethod http://localhost:18081/api/ready
```

Az API ellenőrzését az adatbázis inicializálása után kell futtatni. A tesztkörnyezet leállítása és a **tesztadatok** törlése:

```powershell
docker compose -f compose.smoke.yml down -v
Remove-Item Env:SMOKE_DB_PASSWORD, Env:SMOKE_PORT
```

Ez a Compose tesztvolume-ra vonatkozik, nem a Swarm adatbázis-volume-jára. Korábban létrehozott Compose-volume esetén a már inicializált adatbázis jelszavát kell használni, vagy csak az eldobható tesztvolume-ot újrainicializálni.

A `.github/workflows/ci.yml` ellenőrzései:

| Job | Feladat |
| --- | --- |
| `python-quality` | Ruff lint és formázás |
| `python-tests` | Pytest és coverage |
| `dependency-check` | Lockfile konzisztencia |
| `docker-build` | Image build, Nginx–FastAPI–PostgreSQL integráció, létrehozás/listázás/törlés |
| `publish-images` | Sikeres ellenőrzések után image-publikálás a main branchről |

### 6.3. Funkcionális teszt a Swarm alkalmazáson

```powershell
$baseUrl = 'http://localhost:18080'
$body = @{
    name = 'Functional test'
    category = 'Coding'
    version = '1.0'
    content = 'Review sample Python code.'
} | ConvertTo-Json
$p = Invoke-RestMethod "$baseUrl/api/prompts" -Method Post `
    -ContentType 'application/json' -Body $body
if (-not (Invoke-RestMethod "$baseUrl/api/prompts" | Where-Object id -eq $p.id)) {
    throw 'Saved prompt not found'
}
$r = Invoke-WebRequest "$baseUrl/api/prompts/$($p.id)" -Method Delete -UseBasicParsing
if ($r.StatusCode -ne 204) { throw 'Delete failed' }
if (Invoke-RestMethod "$baseUrl/api/prompts" | Where-Object id -eq $p.id) {
    throw 'Deleted prompt still exists'
}
Write-Host 'PASS: create, read, delete'
```

A böngészőben a mentés, visszaolvasás, szűrés, keresés, másolás és törlés is kipróbálható.

### 6.4. Automatizált Swarm infrastruktúra-tesztek

A `scripts/test-swarm.ps1` futó, egyetlen node-ból álló Swarmot és két egészséges backend replikát feltételez. A publikus teszthez előbb indítsuk el a 7. fejezet szerinti tunnelt, majd az aktuális címmel *(**minta**: https://drawing-veterans-contamination-graham.trycloudflare.com/)* futtassuk:

```powershell
$publicUrl = 'https://[AKTUALIS-URL].trycloudflare.com'
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\test-swarm.ps1 -PublicUrl $publicUrl
$LASTEXITCODE
```

| Teszt | Ellenőrzés | Végső eredmény |
| --- | --- | --- |
| SW-01 | Három szolgáltatás, prompt mentése és visszaolvasása | PASS |
| SW-02 | Overlay hálózatok, volume, secret, portizoláció | PASS |
| SW-03 | Backend skálázása 2-ről 3 egészséges replikára | PASS |
| SW-04 | 30 API-kérés, legalább két különböző instance | PASS |
| SW-05 | Leállított backend konténer automatikus pótlása | PASS |
| SW-06 | Adatbáziskonténer cseréje, rekord megőrzése | PASS |
| SW-07 | Publikus HTTPS felület, readiness és tesztrekord | PASS |
| SW-08 | Két backend replika visszaállítása | PASS |

A szkript időbélyegzett szöveges jegyzőkönyvet készít a `docs/evidence/` mappában, hibánál 1-es kilépési kóddal tér vissza. Publikus URL nélkül az SW-07 kimarad. A szkript szintetikus tesztrekordot hoz létre, szándékosan leállít egy backend konténert és újralétrehozza az adatbázis-konténert; rövid kiesés előfordulhat. A volume-ot nem törli. A visszaállítás után a backend ismét két replikával fut.

## 7. Nyilvános internetes elérhetőség

A PromptVault ingyenes Cloudflare Quick Tunnel segítségével érhető el külső hálózatról. A konténerek továbbra is a helyi Docker Swarmban futnak, a Cloudflare csak az internetes átjárót biztosítja.

**Publikus URL:** a bemutatókor generált aktuális `https://*.trycloudflare.com` cím, amelyet a beadásban kell megadni/frissíteni. A demo igény szerint indul, nem folyamatosan üzemelő szolgáltatás.

```powershell
winget install --id Cloudflare.cloudflared -e
```

Új terminálban, futó Swarm mellett:

```powershell
cloudflared tunnel --protocol http2 --url http://127.0.0.1:18080
```

A terminálban megjelenő tényleges URL-t külön PowerShell-ablakban ellenőrizzük:

```powershell
$publicUrl = 'https://[AKTUALIS-URL].trycloudflare.com'
(Invoke-WebRequest "$publicUrl/" -UseBasicParsing).StatusCode
Invoke-RestMethod "$publicUrl/api/ready"
```

A publikus felület másik hálózatról (akár mobilról) is ellenőrizhető.

## 8. Ismert korlátozások és biztonság

- Egyetlen Swarm-node: a replikáció konténerszintű skálázást és helyreállást demonstrál, nem node-szintű magas rendelkezésre állást.
- Egyetlen PostgreSQL replika és lokális volume: nincs adatbázis-replikáció, automatikus backup vagy node-ok közötti tárolómigráció. A volume nem biztonsági mentés.
- Nincs felhasználói autentikáció vagy jogosultságkezelés. A publikus URL birtokában bárki olvashat, létrehozhat és törölhet promptokat. Ezáltal csak szintetikus adatok tárolása javasolt.
- A prompt verziószáma metaadat; nincs automatikus verziótörténet vagy visszaállítás. A törlés végleges.
- A Quick Tunnel URL ideiglenes, nincs uptime-garancia.
- A CI konténerintegrációs tesztjei nem helyettesítik a helyi Swarm infrastruktúra-teszteket.
- Az egyetemi logók az oktatási projekt arculati elemei; az alkalmazás **nem** hivatalos egyetemi szolgáltatás.

## 9. Projektstruktúra

```text
promptvault-swarm/
├── .github/workflows/ci.yml
├── backend/                 # FastAPI, PostgreSQL repository, Dockerfile
├── database/init.sql        # Adatbázisséma
├── frontend/                # Nginx, Dockerfile, statikus felület és logók
├── tests/test_api.py        # API-tesztek
├── scripts/test-swarm.ps1   # Swarm infrastruktúra-tesztek
├── docs/                    # Dokumentáció, képernyőképek, tesztbizonyítékok
├── compose.smoke.yml        # Integrációs tesztkörnyezet
├── stack.yml                # Swarm deployment
├── pyproject.toml
├── uv.lock
└── README.md
```

## 10. Hivatalos dokumentáció

- [Docker Swarm – stack deployment](https://docs.docker.com/engine/swarm/stack-deploy/)
- [Docker Swarm – secrets](https://docs.docker.com/engine/swarm/secrets/)
- [Cloudflare Quick Tunnels](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/do-more-with-tunnels/trycloudflare/)
- [uv](https://docs.astral.sh/uv/)
- [FastAPI](https://fastapi.tiangolo.com/)
