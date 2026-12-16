# Arquitetura Multi-Perfil — "O Meu Saldo"

> **Objetivo**: permitir que a mesma app, instalada num único dispositivo, seja usada por 2 ou mais pessoas (ex.: casal, família), cada uma com os seus próprios movimentos, categorias, contas fixas, mealheiro e ciclo financeiro — sem interferência entre perfis.

---

## 1. Especificação (SPARC: Specification)

### 1.1 Requisitos Funcionais

| ID | Requisito |
|----|-----------|
| RF-1 | Criar perfis com nome, emoji/avatar e cor distintiva |
| RF-2 | Selecionar perfil no arranque da app (ecrã de escolha) |
| RF-3 | Trocar de perfil em qualquer momento (drawer) |
| RF-4 | Cada perfil tem dados **fisicamente isolados**: transações, categorias, contas fixas, dicionário |
| RF-5 | Cada perfil tem definições financeiras próprias: `diaCorte`, `poupancaInicial` |
| RF-6 | Tema, cor da app, idioma e modo privacidade permanecem **globais** (preferências do dispositivo) |
| RF-7 | Migração automática e não destrutiva dos dados existentes → perfil "principal" |
| RF-8 | Backup/restauro CSV opera sobre o perfil ativo |
| RF-9 | (Opcional) PIN por perfil, com hash salgado e bloqueio progressivo |
| RF-10 | Eliminar perfil com confirmação + aviso de exportação prévia |

### 1.2 Requisitos Não-Funcionais

- **Compatibilidade**: utilizadores existentes não perdem um único registo; a app com 1 perfil comporta-se exatamente como hoje.
- **Isolamento**: impossível cruzar dados entre perfis por construção (ficheiros de BD distintos).
- **Regressão mínima**: zero alterações ao esquema SQL existente.
- **Escalabilidade**: N perfis sem alteração arquitetural (o registo suporta crescimento 10x).
- **Segurança**: sem segredos no código; PIN nunca armazenado em texto claro.

### 1.3 Decisão Arquitetural (ADR-001): Base de dados por perfil vs. coluna `perfil_id`

| Critério | A: Coluna `perfil_id` em todas as tabelas | B: Ficheiro DB por perfil ✅ |
|---|---|---|
| Migração de dados existentes | Invasiva (ALTER em 4 tabelas, UNIQUE composto) | **Nula** — `financas.db` atual torna-se o perfil principal |
| Alterações às consultas | Todas as queries precisam `WHERE perfil_id = ?` | **Nenhuma** |
| Risco de fuga de dados entre perfis | Alto (uma query esquecida = fuga) | **Impossível** (isolamento físico) |
| Eliminar um utilizador | DELETE em cascata frágil | Apagar um ficheiro |
| Agregações entre perfis (futuro) | Fácil | Requer abrir múltiplas BDs |
| Backup CSV | Formato alterado | Formato mantido |

**Decisão: Opção B.** O [`DatabaseHelper`](../lib/database_helper.dart) é parametrizado pelo nome do ficheiro; todo o código de domínio (ciclos, saldos arrastados, contas fixas) permanece intacto. Um pequeno **registo de perfis** (`perfiles.db`) guarda os metadados.

---

## 2. Arquitetura (SPARC: Architecture)

### 2.1 Diagrama de Componentes

```mermaid
flowchart TB
    subgraph UI["Camada UI"]
        Picker["PerfilPickerPage"]
        Gestao["GestaoPerfisPage"]
        Home["HomeSwitcher<br/>(main.dart)"]
    end

    subgraph SVC["Camada de Serviços (nova)"]
        PS["ProfileService<br/>CRUD + perfil ativo"]
        SS["SettingsService<br/>prefs prefixadas"]
        MS["MigrationService<br/>migração única"]
        Sec["SecurityService<br/>PIN hash/lockout"]
    end

    subgraph DATA["Camada de Dados"]
        DH["DatabaseHelper<br/>instanceFor(dbFile)"]
        REG[("perfiles.db<br/>REGISTO de perfis")]
        DB1[("financas.db<br/>perfil principal")]
        DBN[("perfil_<id>.db<br/>perfis seguintes")]
        SP[("SharedPreferences<br/>chaves perfil_<id>_*")]
    end

    Picker --> PS
    Gestao --> PS
    Gestao --> Sec
    Home --> SS
    Home --> DH
    PS --> REG
    MS --> REG
    MS --> SP
    SS --> SP
    DH --> DB1
    DH --> DBN
```

### 2.2 Modelo de Dados — Registo de Perfis (`perfiles.db`)

O esquema das bases de dados de perfil (transações, categorias, recurring_tasks, dictionary) **permanece exatamente igual** ao atual (versão 7).

```mermaid
erDiagram
    PERFIL ||--|| DB_FILE : "aponta para"
    PERFIL {
        int id PK
        string nome "unico"
        string emoji "avatar"
        string cor "hex ou ARGB"
        string db_file "financas.db ou perfil_N.db"
        string pin_hash "NULL se sem PIN"
        string pin_salt "NULL se sem PIN"
        string falhas_pin "lockout progressivo"
        string criado_em "ISO8601"
        int ordem "ordenacao no picker"
    }
```

> **Nota**: `perfil.db_file` do primeiro perfil é `financas.db` — o ficheiro existente. Perfis novos recebem `perfil_<id>.db` criado com o mesmo `_createDB` atual (semente de categorias base incluída).

### 2.3 Fluxo de Arranque (com migração)

```mermaid
flowchart TD
    A["main() arranque"] --> B{"MigrationService:<br/>migração já feita?"}
    B -- "Não" --> C["1. Criar perfiles.db<br/>2. Perfil 'principal' ← financas.db<br/>3. Copiar prefs globais → perfil_1_*<br/>4. Marcar migrado"]
    B -- "Sim" --> D{"Quantos perfis?"}
    C --> D
    D -- "1" --> E["Abrir perfil único<br/>→ HomeSwitcher direto<br/>(comportamento atual)"]
    D -- ">1" --> F{"Perfil ativo<br/>em sessão?"}
    F -- "Não" --> G["PerfilPickerPage"]
    F -- "Sim" --> H["HomeSwitcher<br/>com perfil ativo"]
    G --> H
```

### 2.4 Sequência — Trocar de Perfil

```mermaid
sequenceDiagram
    actor U as Utilizador
    participant D as Drawer (HomeSwitcher)
    participant P as PerfilPickerPage
    participant PS as ProfileService
    participant Sec as SecurityService
    participant SS as SettingsService
    participant DH as DatabaseHelper

    U->>D: toca "Trocar perfil"
    D->>P: navegar
    P->>PS: listarPerfis()
    PS-->>P: [Perfil]
    U->>P: seleciona perfil
    alt perfil protegido com PIN
        P->>Sec: verificarPin(id, pin)
        Sec-->>P: ok / falha (lockout)
    end
    P->>PS: setPerfilAtivo(id)
    P->>D: pop até Home (rebuild)
    D->>SS: ler prefs "perfil_<id>_*" (diaCorte, poupancaInicial)
    D->>DH: instanceFor(perfil.dbFile)
    D->>D: reset estado + _iniciarApp()
    D-->>U: dashboard do perfil selecionado
```

### 2.5 Nova Estrutura de Ficheiros (modular, <500 linhas cada)

```
lib/
├── models/
│   └── perfil.dart                 # Entidade Perfil (immutable, ~80 linhas)
├── services/
│   ├── profile_service.dart        # CRUD registo + perfil ativo (~150)
│   ├── settings_service.dart       # Abstração prefs prefixadas (~100)
│   ├── migration_service.dart      # Migração única v1 (~120)
│   └── security_service.dart       # PIN: hash salgado + lockout (~110)
├── pages/
│   ├── perfil_picker_page.dart     # Grelha de avatares (~180)
│   └── gestao_perfis_page.dart     # Criar/editar/eliminar (~250)
├── database_helper.dart            # REFACTO: parametrizado por dbFile
└── main.dart                       # Integração: gate + drawer + reset de estado
```

### 2.6 Refactor-chave do [`DatabaseHelper`](../lib/database_helper.dart)

**Antes** (singleton rígido):

```dart
static Database? _database;
Future<Database> get database async {
  if (_database != null) return _database!;
  _database = await _initDB('financas.db');
  return _database!;
}
```

**Depois** (fábrica por perfil, retrocompatível):

```dart
// Mapa de ligações em cache: um Database por ficheiro de perfil
static final Map<String, Database> _databases = {};

/// Alias retrocompatível: aponta sempre para o perfil ativo.
/// NovaConsulta em [ProfileService] define este valor na troca de perfil.
static String _dbFileAtivo = 'financas.db';

static DatabaseHelper get instance => DatabaseHelper._paraFicheiro(_dbFileAtivo);

static DatabaseHelper _paraFicheiro(String dbFile) { ... }

static void definirPerfilAtivo(String dbFile) => _dbFileAtivo = dbFile;

Future<Database> get database async {
  if (_databases[_dbFileAtivo] != null) return _databases[_dbFileAtivo]!;
  _databases[_dbFileAtivo] = await _initDB(_dbFileAtivo);  // onCreate/onUpgrade inalterados
  return _databases[_dbFileAtivo]!;
}
```

> **Benefício**: [`NovaCategoriaPage`](../lib/nova_categoria_page.dart) e [`DespesasFixasPage`](../lib/despesas_fixas_page.dart) continuam a usar `DatabaseHelper.instance` sem qualquer alteração — o alias encaminha para o perfil ativo.

### 2.7 Estratégia de Preferências (SettingsService)

| Chave atual (global) | Destino | Motivo |
|---|---|---|
| `diaCorte` | `perfil_<id>_diaCorte` | Ciclo financeiro é pessoal |
| `poupancaInicial` | `perfil_<id>_poupancaInicial` | Mealheiro é pessoal |
| `isDarkMode`, `appColor`, `idiomaApp`, `isPrivacidadeAtiva` | Globais (inalterados) | Preferência do dispositivo |

O [`SettingsService`](lib/services/settings_service.dart) é a **única via** de acesso a prefs financeiras — elimina o risco de chaves soltas espalhadas (problema atual visível em [`main.dart`](lib/main.dart)).

---

## 3. Integração (SPARC: Implementation — pontos de integração)

### 3.1 Estado de sessão

```dart
// main.dart — novo notificador global
final ValueNotifier<Perfil?> perfilAtivoNotifier = ValueNotifier(null);
```

- `FinancasApp` reconstrói `HomeSwitcher` quando `perfilAtivoNotifier` muda.
- Ao trocar de perfil, `HomeSwitcher` **reseta**: controllers de texto, `_categoriaSelecionada`, `_mesAtual` (re-ajustado ao `diaCorte` do perfil), caches de dados.

### 3.2 Backup CSV

- **Exportar**: nome do ficheiro passa a `backup_financas_<nomePerfil>.csv`; formato interno **inalterado** (compatível com restores antigos).
- **Importar**: destino = perfil ativo; o diálogo indica claramente "Será importado para o perfil **X**".
- **Opcional futuro**: `META,Perfil,<nome>` no cabeçalho para restauração multi-perfil completa.

### 3.3 Segurança (PIN opcional)

- `SecurityService.gerarHash(pin, salt)`: SHA-256 iterado (~10k rounds) com salt de `Random.secure()` — via pacote `crypto: ^3.0.6` (nova dependência em [`pubspec.yaml`](pubspec.yaml)).
- Lockout progressivo: 1.ª falha → 1s; 2.ª → 5s; n.ª → 2^n s (cap 60s), persistido no registo.
- **Nota honesta**: PIN local é proteção de conveniência contra curiosos, não criptografia dos dados. Para dados cifrados em repouso seria necessária outra estratégia (fora do âmbito desta fase).

### 3.4 Frameworks e versões (Framework Currency)

| Dependência | Versão alvo | Estado | Nota |
|---|---|---|---|
| `sqflite` | ^2.4.3 (atual) | ✅ Corrente | Suporta múltiplas BDs abertas em cache — base da solução |
| `path` | ^1.9.1 (atual) | ✅ Corrente | Sem alterações |
| `shared_preferences` | ^2.5.5 (atual) | ✅ Corrente | Sem alterações |
| `crypto` | ^3.0.6 (**nova**) | ✅ Corrente | Hash do PIN |
| `flutter_lints` | ^6.0.0 | ✅ Corrente | Sem alterações |

Nenhuma dependência deprecada identificada; nenhuma upgrade disruptive necessária.

---

## 4. Refinamento (SPARC: Refinement)

### 4.1 Performance

- Ligações BD em cache por ficheiro (`Map<String, Database>`) → zero custo de reabertura ao alternar perfis.
- Consultas por perfil já ganham localidade (ficheiros pequenos = scans rápidos); sem necessidade de índices extra nesta fase.
- `processarDespesasFixas`/`processarSaldosAnteriores` correm apenas para o perfil ativo no arranque (idêntico a hoje).

### 4.2 Riscos e Mitigações

| Risco | Mitigação |
|---|---|
| Esquecer trocar contexto de perfil numa chamada | Alias `instance` → perfil ativo; `SettingsService` como única via de prefs |
| Eliminação acidental de perfil | Dupla confirmação + diálogo sugerindo exportação prévia |
| Importar CSV no perfil errado | Diálogo mostra perfil ativo em destaque |
| Migração corrompida a meio | Idempotente + não destrutiva (nunca apaga/move `financas.db`; só insere no registo) |
| Dados existentes com chaves prefs antigas | Migração copia (não move) chaves; chave-guarda `perfisMigrado_v1` |

### 4.3 Âncoras TDD (testes antes da implementação)

1. `ProfileService.criarPerfil` → rejeita nome duplicado; cria linha + ficheiro DB com categorias base.
2. `ProfileService.eliminarPerfil` → apaga linha **e** ficheiro; protege último perfil restante.
3. `MigrationService` → com `financas.db` existente cria perfil "principal" apontando ao ficheiro; idempotente (2.ª execução = no-op); copia `diaCorte`/`poupancaInicial` para prefixo.
4. `SettingsService` → leitura/escrita com prefixo correto; fallback ao default se ausente.
5. `SecurityService` → hash+salt determinístico; verificação correta/falha; lockout cresce com falhas.
6. `DatabaseHelper.instanceFor` → dois perfis não partilham linhas (isolamento físico).
7. `HomeSwitcher` (widget test) → com 1 perfil não mostra picker; com 2+, mostra.

### 4.4 Plano de Implementação por Fases

| Fase | Entrega | Valor |
|---|---|---|
| **1 — Núcleo** | `Perfil`, `ProfileService`, refactor `DatabaseHelper`, `MigrationService` | Fundação sem UI |
| **2 — UI** | Picker + Gestão de perfis + gate no arranque + drawer | Utilizável |
| **3 — Definições** | `SettingsService` prefixado; diaCorte/poupancaInicial por perfil | Isolamento completo |
| **4 — Segurança** | PIN opcional por perfil | Privacidade reforçada |
| **5 — Backup** | CSV por perfil + fluxo de eliminação seguro | Operação completa |

---

## 5. Conclusão (SPARC: Completion)

A solução oferece **multi-perfil real com isolamento físico de dados**, migração zero-perda para utilizadores existentes, e regressão mínima — todo o motor financeiro (ciclos, saldos arrastados, contas fixas) permanece intacto. A fronteira modular (models / services / pages) mantém o codebase extensível para futuras evoluções (ex.: agregado familiar combinado, sincronização).
