# Arquitetura de Auto-Update (OTA) — Repositório Público, Sem Token

## 1. Visão Geral

O auto-update do **O Meu Saldo** (Flutter / Android) usa os **GitHub Releases
públicos** do repositório `nukam0s/o-Meu-Saldo`. A aplicação **não contém
qualquer token ou segredo**: a verificação e o download do APK são feitos
através de pedidos HTTPS não autenticados à API pública do GitHub.

O fluxo é composto por:

1. **Verificação** (`UpdateService.verificarAtualizacao`) — consulta
   `releases/latest`, valida o JSON, compara a versão semântica com a
   instalada (via `PackageInfo` + `pub_semver`) e devolve um resultado
   tipado.
2. **Download verificado** (`UpdateService.descarregarEInstalar`) — obtém o
   APK pelo endpoint do asset (`Accept: application/octet-stream`), calcula
   SHA-256 em streaming, valida o digest antes de passar de `.part` para
   `.apk` e abre o instalador Android (`OpenFilex.open`).
3. **UI** (`UpdateDialog`) — mostra versão/changelog, progresso (com suporte
   a indeterminado), erros reais, cancelamento e a opção "Mais Tarde"
   (ignora aquela versão).

O auto-update é **exclusivamente Android** (`!kIsWeb &&
defaultTargetPlatform == TargetPlatform.android`). Noutras plataformas a
verificação devolve `UpdateNotApplicable`, o item de menu é ocultado e o
download é recusado sem descarregar nenhum APK.

---

## 2. API do GitHub (sem autenticação)

### 2.1. Último release

```
GET https://api.github.com/repos/nukam0s/o-Meu-Saldo/releases/latest
Accept: application/vnd.github+json
X-GitHub-Api-Version: 2022-11-28
User-Agent: o-Meu-Saldo-Updater/1.0 (+https://github.com/nukam0s/o-Meu-Saldo)
```

Timeout: **15 s**. Não é enviado nenhum cabeçalho de autenticação.

### 2.2. Download do APK

O download prefere o **endpoint do asset** (que responde com um redirect
para uma URL assinada de `objects.githubusercontent.com`):

```
GET https://api.github.com/repos/nukam0s/o-Meu-Saldo/releases/assets/<asset_id>
Accept: application/octet-stream
User-Agent: o-Meu-Saldo-Updater/1.0 (+https://github.com/nukam0s/o-Meu-Saldo)
```

Novamente, **sem qualquer token**. O cliente HTTP segue o redirect. O
download só aceita URLs `https` cujos hosts estejam na lista permitida:
`github.com`, `api.github.com`, `objects.githubusercontent.com` (sem
credenciais no URL e sem portas além de 443).

### 2.3. Respostas HTTP

| Estado | Resultado tipado |
| :--- | :--- |
| `200` | Parse validado → `UpdateAvailable` / `UpdateUpToDate` (ou `UpdateCheckError` se o JSON/release for inválido) |
| `404` | `UpdateNoRelease` (distinto de erro: ainda não há releases) |
| `403` com rate limit (`x-ratelimit-remaining: 0`, `retry-after` ou mensagem `rate limit`) | `UpdateCheckError(kind: rateLimited)` |
| `401` / outros `4xx`/`5xx` | `UpdateCheckError(kind: httpError, statusCode: ...)` |
| Timeout / `SocketException` / `ClientException` / TLS | `UpdateCheckError(kind: timeout/network)` |
| JSON malformado | `UpdateCheckError(kind: malformedResponse)` |

Erros **nunca** são reportados como "a app já está atualizada". A verificação
manual mostra a mensagem real; a automática é silenciosa (não mostra falsos
"atualizado" nem rebenta).

---

## 3. Versões (semver)

- Dependência: `pub_semver`.
- Versão local: `package_info_plus` (`PackageInfo.version` +
  `PackageInfo.buildNumber`).
- Tag do release: `v1.0.5` → versão `1.0.5`, build `0`; `v1.0.5+7` → versão
  `1.0.5`, build `7`; pré-releases (`v1.0.5-beta.1+7`) são suportadas.
- Comparação: primeiro `major.minor.patch` e pré-release (ignorando
  metadados de build semver); em empate, compara o build number.
- Versões/tags inválidas produzem `VersionParseException` /
  `UpdateCheckError(kind: invalidVersion)` — nunca são tratadas como `0.0.0`.

Implementação testável em `lib/models/app_version.dart`.

---

## 4. Modelo e validação do release (`lib/models/app_update_info.dart`)

O parse é defensivo e devolve `ReleaseParseSuccess` ou `ReleaseParseFailure`
(com `kind` + mensagem), sem `catch` silencioso:

- `tag_name`: obrigatório e semver válido.
- `body`: opcional, mas se presente tem de ser `String`.
- `html_url`: obrigatório, `https` e host permitido.
- `assets`: lista; escolhe o **primeiro** asset cujo nome termina em `.apk`.
- Asset APK: `id` > 0, `name`, `browser_download_url` (`https` + host
  permitido), `size` opcional (> 0), `digest` no formato `sha256:<64 hex>`.
- **Sem digest SHA-256 válido o release é rejeitado**
  (`missingDigest`/`invalidDigest`) para não instalar binários não
  verificados. Como fallback opcional, se existir um asset irmão
  `<nome>.apk.sha256`, é guardada a URL da API desse asset para obter o
  digest antes do download.
- `apkUrl` é construído como
  `https://api.github.com/repos/nukam0s/o-Meu-Saldo/releases/assets/<id>`.

---

## 5. Download, integridade e instalação

`UpdateService.descarregarEInstalar`:

1. **Guarda de plataforma**: só corre em Android.
2. **Digest esperado**: usa `asset.digest` ou, em fallback, descarrega o
   asset `.apk.sha256` (máx. 4 KB, timeout 15 s, `Accept` adequado, sem
   auth) e valida o conteúdo hex.
3. **Ficheiro temporário seguro**: nome fixo
   `atualizacao_<versão-sanitizada>_<build>.apk` em
   `getTemporaryDirectory()`. A sanitização permite apenas
   `[A-Za-z0-9._+-]`, neutraliza `..` e separadores de caminho, e o caminho
   final é confirmado com `path.isWithin` dentro da pasta temporária.
4. **Escrita atómica**: escreve em `<final>.part`, fecha o `IOSink` num
   `try/finally`, calcula SHA-256 em streaming (`Sha256Verifier` com
   `crypto`), e só depois de `digestsMatch` é que renomeia `.part` → `.apk`.
   Em qualquer falha/cancelamento o `.part` (e o `.apk` em caso de erro de
   instalação) é apagado.
5. **Rede**: timeouts de ligação (30 s), inatividade do stream (20 s) e
   total (10 min); retry limitado (3 tentativas, backoff 1 s/2 s) apenas
   para erros transitórios (timeouts, rede, HTTP 408/429/5xx). **Nunca**
   há retry para falha de digest, cancelamento ou erro de validação.
6. **Tamanho**: se o asset indicar `size`, valida `content-length` (quando
   conhecido), impede ultrapassar o tamanho e confirma o total no fim.
7. **Progresso**: callback `UpdateDownloadProgress` com percentagem 0–100
   ou `null` (indeterminado quando `content-length` é desconhecido),
   atualizado com throttle (≥200 ms ou variação ≥2%).
8. **Cancelamento**: `UpdateCancelToken` é verificada no loop, na ligação e
   durante a espera entre retries; o stream é cancelado de imediato.
9. **Instalador**: `OpenFilex.open` devolve `OpenResult`. `permissionDenied`
   gera uma mensagem a indicar que o utilizador deve ativar
   **"Instalar apps desconhecidas"** nas definições do Android; outros
   erros também são devolvidos como falha clara (o diálogo não fica preso em
   "A instalar…").

---

## 6. Integração na app

- **Arranque (`main.dart`)**: a verificação automática só corre em Android e
  no máximo **uma vez por sessão** (`UpdateService` guarda a flag), mesmo que
  o ecrã seja reconstruído (troca de perfil, regresso da página de despesas
  fixas).
- **Persistência (`SettingsService`)**: guarda em `SharedPreferences` globais:
  - `update_lastCheckAt` — última verificação bem-sucedida; a verificação
    automática só repete após **24 h**.
  - `update_skipVersion` — chave `<versão>+<build>` escolhida em
    "Mais Tarde"; a verificação automática não volta a incomodar com essa
    versão.
  - A verificação **manual** ignora sempre o intervalo e a versão ignorada.
- **Menu lateral**: o item "Verificar Atualizações" só aparece em Android.
- **`UpdateDialog`**:
  - `PopScope`: durante o download, voltar cancela o download e fecha o
    diálogo (não ficam downloads em background); em `dispose` o token é
    cancelado por segurança.
  - Botão "Cancelar" durante o download.
  - Mostra a mensagem de erro real devolvida pelo serviço.
  - Suporta progresso indeterminado.
  - "Mais Tarde" persiste a versão ignorada antes de fechar.
  - Todos os callbacks verificam `mounted`.

---

## 7. Consistência de versão nas releases (GitHub Actions)

`.github/workflows/android_build.yml`:

- Lê `version:` do `pubspec.yaml` (ex.: `1.0.5+7`).
- Compila o APK com essa versão (o Flutter aplica-a como `versionName` /
  `versionCode`, que é o que `PackageInfo` reporta na app instalada).
- Publica o release com a tag `v<versão>` (ex.: `v1.0.5+7`) usando
  `softprops/action-gh-release`, com o APK anexado.
- **É necessário fazer bump manual de `version:` no `pubspec.yaml` antes de
  publicar.** Sem bump, a tag colide com a anterior e/ou as apps instaladas
  consideram-se atualizadas (não há loop de atualização).

Os segredos de assinatura (`KEYSTORE_*`, `KEY_*`) continuam apenas nos
GitHub Actions Secrets; nenhum segredo é embutido no código da app.

---

## 8. Testes

`test/` (usar `flutter test`):

- `app_version_test.dart` — parsing de tags/versões (pré-release, build
  metadata, inválidas) e comparação semver + build number.
- `app_update_info_test.dart` — parsing do JSON do GitHub (seleção do
  primeiro `.apk`, digest, fallback `.apk.sha256`, JSON malformado, asset ou
  digest em falta, URLs não HTTPS/hosts proibidos, campos inválidos).
- `update_security_test.dart` — validação de URLs/hosts, parsing de digest e
  `.sha256`, sanitização de nomes de ficheiro (path traversal), verificação
  SHA-256 em streaming.

Comandos de verificação:

```
flutter pub get
flutter analyze
flutter test
```

---

## 9. Resumo de segurança

- Repositório público + API do GitHub sem autenticação: **zero tokens na
  app**.
- Validação estrita de URLs (`https`, hosts permitidos).
- SHA-256 obrigatório (ou via asset `.apk.sha256`) antes de qualquer
  instalação; ficheiro só é instalado após verificação.
- Escrita atómica `.part` → `.apk`, limpeza de temporários e cancelamento
  seguro.
- Erros reais e distintos de "sem releases" ou "já atualizado".
- Auto-update restrito a Android.
