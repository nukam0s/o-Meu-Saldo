<div align="center">
  <h1>💰 O Meu Saldo</h1>
  <p><i>Uma ferramenta eficiente e fácil de usar para ter controlo total sobre as tuas finanças pessoais.</i></p>
  <p>
    <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.13%2B-02569B?logo=flutter">
    <img alt="Platform" src="https://img.shields.io/badge/Plataforma-Android%20%7C%20iOS%20%7C%20Web-success">
    <img alt="License" src="https://img.shields.io/badge/Licen%C3%A7a-Todos%20os%20direitos%20reservados-red">
  </p>
</div>

---

## 📱 Sobre o Projeto

O **Meu Saldo** é uma aplicação desenvolvida em [Flutter](https://flutter.dev/) focada em descomplicar a gestão financeira do dia a dia. Foi desenhada para oferecer uma experiência de utilização fluida, permitindo-te registar, monitorizar e compreender rapidamente para onde vai o teu dinheiro — com ciclos mensais personalizados, orçamentos por categoria, mealheiro e muito mais.

---

## ✨ Funcionalidades

### 📊 Dashboard Completo
- **Saldo Atual** e **Saldo Previsto Final** (conta com orçamentos e poupança)
- Receitas, Despesas e Poupança do ciclo atual
- **Gráfico de Despesas por Categoria** (Pie Chart interativo)

### 🔄 Ciclos Personalizáveis
- Configura o **dia de início do mês** (dia do ordenado)
- Navega livremente entre ciclos passados e futuros
- Formato intuitivo: ex: "28 Jul - 27 Ago"

### 🐖 Mealheiro
- Poupança total acumulada desde o início
- Valor inicial ajustável (dinheiro poupado antes de usar a app)
- Depósitos e levantamentos funcionam como **transferências**:
  - **Transferir para Poupança** — sai do saldo disponível e entra no Mealheiro
  - **Retirar da Poupança** — sai do Mealheiro e volta ao saldo disponível
- Internamente (base de dados, backups CSV e cálculos) os tipos mantêm-se `Poupança` e `Retirar Poupança`; apenas a apresentação na interface usa os nomes acima

### 🏷️ Categorias com Orçamentos
- Adiciona, remove e gere categorias personalizadas
- Define **limites mensais** por categoria
- Barras de progresso com cores (verde/laranja/vermelho)
- Indicação do **valor disponível** ou **excedido** em parêntesis

### 🔁 Contas Fixas
- Movimentos recorrentes mensais (despesas, receitas e transferências de/para a poupança)
- **Edição** direta na lista ao tocar num item
- **Diferenciação visual** por tipo (ícones e cores diferentes)

### 🔒 Modo Privacidade
- Ofusca todos os valores financeiros no dashboard (`••••••`)
- Toggle rápido na sidebar

### 💾 Backup e Restore
- Exporta todos os dados (movimentos, categorias, contas fixas, definições) para CSV
- Restaura backups completos via ficheiro CSV
- Partilha via apps do telemóvel

### 🎨 Personalização
- **Tema claro/escuro** com toggle rápido
- **8 cores** à escolha para a app
- Interface Material 3

### 🧠 Dicionário Automático
- A app **aprende** a categorizar despesas pela descrição
- Sugere automaticamente a categoria ao escrever

### 🌐 Idioma (Português / Inglês)
- Alterna entre **Português** e **Inglês** com um toggle na sidebar
- Categorias padrão traduzidas (Supermercado → Groceries, Habitação → Housing, etc.)
- Todos os textos da interface são traduzidos em tempo real
- Preferência guardada e persistente entre sessões
- Dados existentes na BD não são afetados — apenas a apresentação muda

---

## 🛠️ Tech Stack

| Tecnologia | Uso |
|---|---|
| **Flutter + Dart** | Framework principal |
| **sqflite** | Base de dados local (SQLite) |
| **SharedPreferences** | Definições persistidas |
| **pie_chart** | Gráficos de despesas |
| **share_plus + file_picker** | Backup e restore |
| **flutter_localizations** | Suporte nativo PT/EN |
| **GitHub Actions** | CI/CD — compilação automática |

---

## 📄 Licença

© O Meu Saldo. Todos os direitos reservados.