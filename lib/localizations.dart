import 'package:flutter/material.dart';

final ValueNotifier<String> idiomaNotifier = ValueNotifier('pt');

class L10n {
  final String lang;
  L10n(this.lang);

  static L10n of(BuildContext context) {
    return Localizations.of<L10n>(context, L10n) ?? L10n('pt');
  }

  // --- MAPA DE TRADUÇÕES ---
  static const Map<String, Map<String, String>> _translations = {
    // ===== UI GERAL =====
    'appTitle': {'pt': 'O meu Saldo', 'en': 'My Balance'},
    'saldoAtual': {'pt': 'Saldo Atual', 'en': 'Current Balance'},
    'previstoFinal': {'pt': 'Previsto Final', 'en': 'Projected Final'},
    'receitas': {'pt': 'Receitas', 'en': 'Income'},
    'despesas': {'pt': 'Despesas', 'en': 'Expenses'},
    'poupado': {'pt': 'Poupado', 'en': 'Saved'},
    'meuMealheiro': {'pt': 'O Meu Mealheiro', 'en': 'My Piggy Bank'},
    'poupadoDesdeInicio': {'pt': 'Poupado desde o início', 'en': 'Saved since the beginning'},
    'despesasPorCategoria': {'pt': 'Despesas por Categoria', 'en': 'Expenses by Category'},
    'orcamentos': {'pt': 'Os Meus Orçamentos', 'en': 'My Budgets'},
    'semOrcamentos': {'pt': 'Ainda não tens orçamentos ou gastos este mês.', 'en': 'You have no budgets or expenses this month.'},
    'disponivel': {'pt': 'disponível', 'en': 'available'},
    'excedido': {'pt': 'excedido', 'en': 'over budget'},
    'semLimiteDefinido': {'pt': 'Sem limite definido', 'en': 'No limit set'},
    // ===== TABS =====
    'resumo': {'pt': 'Resumo', 'en': 'Summary'},
    'tabDespesas': {'pt': 'Despesas', 'en': 'Expenses'},
    'tabReceitas': {'pt': 'Receitas', 'en': 'Income'},
    'tabPoupanca': {'pt': 'Poupança', 'en': 'Savings'},
    // ===== SIDEBAR =====
    'contasFixasPoupancas': {'pt': 'Contas Fixas e Poupanças', 'en': 'Recurring & Savings'},
    'gerirCategorias': {'pt': 'Gerir Categorias', 'en': 'Manage Categories'},
    'diaInicioMes': {'pt': 'Dia de Início do Mês', 'en': 'Month Start Day'},
    'atualmenteDia': {'pt': 'Atualmente: Dia', 'en': 'Currently: Day'},
    'ajustarMealheiroInicial': {'pt': 'Ajustar Mealheiro Inicial', 'en': 'Adjust Initial Savings'},
    'modoPrivacidade': {'pt': 'Modo Privacidade', 'en': 'Privacy Mode'},
    'ativo': {'pt': 'Ativo', 'en': 'On'},
    'inativo': {'pt': 'Inativo', 'en': 'Off'},
    'exportarBackup': {'pt': 'Exportar Backup (Excel)', 'en': 'Export Backup (Excel)'},
    'restaurarBackup': {'pt': 'Restaurar Backup (Excel)', 'en': 'Restore Backup (Excel)'},
    'escolherCor': {'pt': 'Escolher Cor da App', 'en': 'Choose App Color'},
    'diaPagamento': {'pt': 'Dia de pagamento (1 a 31)', 'en': 'Payment day (1 to 31)'},
    'mealheiroInicial': {'pt': 'Mealheiro Inicial', 'en': 'Initial Savings'},
    'mealheiroIntro': {'pt': 'Introduz o dinheiro que já tinhas poupado antes de usares a app. Este valor não afeta o saldo do mês atual.', 'en': 'Enter the money you had saved before using the app. This does not affect the current month balance.'},
    'valorGuardado': {'pt': 'Valor Guardado (€)', 'en': 'Saved Amount (€)'},
    'novoMovimento': {'pt': 'Novo Movimento', 'en': 'New Transaction'},
    'editarMovimento': {'pt': 'Editar Movimento', 'en': 'Edit Transaction'},
    'tipo': {'pt': 'Tipo', 'en': 'Type'},
    'categoria': {'pt': 'Categoria', 'en': 'Category'},
    'descricao': {'pt': 'Descrição', 'en': 'Description'},
    'valor': {'pt': 'Valor (€)', 'en': 'Amount (€)'},
    'diaPagamento2': {'pt': 'Dia do pagamento', 'en': 'Payment day'},
    'repetirTodosMeses': {'pt': 'Repetir todos os meses', 'en': 'Repeat every month'},
    'gravarMovimento': {'pt': 'Gravar Movimento', 'en': 'Save Transaction'},
    'guardarAlteracoes': {'pt': 'Guardar Alterações', 'en': 'Save Changes'},
    'movimentoApagado': {'pt': 'Movimento apagado.', 'en': 'Transaction deleted.'},
    'novaCategoria': {'pt': 'Nome da nova categoria', 'en': 'New category name'},
    'adicionar': {'pt': 'Adicionar', 'en': 'Add'},
    'tocarParaDefinirLimite': {'pt': 'Toca numa categoria para definir um limite mensal.', 'en': 'Tap a category to set a monthly limit.'},
    'orcamento': {'pt': 'Orçamento', 'en': 'Budget'},
    'limiteMensal': {'pt': 'Limite Mensal (€)', 'en': 'Monthly Limit (€)'},
    'limiteAtual': {'pt': 'Limite:', 'en': 'Limit:'},
    'semLimite': {'pt': 'Sem limite definido', 'en': 'No limit set'},
    'novaRegra': {'pt': 'Nova Regra Automática', 'en': 'New Recurring Rule'},
    'editarContaFixa': {'pt': 'Editar Conta Fixa', 'en': 'Edit Recurring'},
    'poupancaAutomatica': {'pt': 'Poupança Automática - Dia', 'en': 'Auto Savings - Day'},
    'deCadaMes': {'pt': 'de cada mês', 'en': 'of every month'},
    'gravarRegra': {'pt': 'Gravar Regra', 'en': 'Save Rule'},
    'contaFixaApagada': {'pt': 'Conta fixa apagada.', 'en': 'Recurring item deleted.'},
    'semMovimentosFixos': {'pt': 'Ainda não tens movimentos fixos configurados.', 'en': 'No recurring transactions configured yet.'},
    'diaDoMes': {'pt': 'Dia do Mês (1-31)', 'en': 'Day of Month (1-31)'},
    'recorrenteMensal': {'pt': 'Recorrente Mensal', 'en': 'Monthly Recurring'},
    'dataEspecifica': {'pt': 'Data Específica', 'en': 'Specific Date'},
    'selecionarData': {'pt': 'Selecionar Data', 'en': 'Select Date'},
    'nenhumaDataSelecionada': {'pt': 'Nenhuma data selecionada', 'en': 'No date selected'},
    'dataLabel': {'pt': 'Data', 'en': 'Date'},
    'cicloLabel': {'pt': 'Ciclo', 'en': 'Cycle'},
    'pesquisarEm': {'pt': 'Pesquisar em', 'en': 'Search in'},
    'transferencia': {'pt': 'Transferência', 'en': 'Transfer'},
    'tipoPoupancaLabel': {'pt': 'Transferir para Poupança', 'en': 'Transfer to Savings'},
    'tipoRetirarPoupancaLabel': {'pt': 'Retirar da Poupança', 'en': 'Withdraw from Savings'},
    'ajudaPoupanca': {'pt': 'Sai do saldo disponível e entra no Mealheiro.', 'en': 'Leaves your available balance and goes into the Mealheiro (savings).'},
    'ajudaRetirarPoupanca': {'pt': 'Sai do Mealheiro e volta ao saldo disponível.', 'en': 'Leaves the Mealheiro (savings) and goes back to your available balance.'},
    'semRegistos': {'pt': 'Ainda não há registos de', 'en': 'No records of'},
    'nesteCiclo': {'pt': 'neste ciclo.', 'en': 'in this cycle.'},
    'nenhumResultado': {'pt': 'Nenhum resultado encontrado para essa pesquisa.', 'en': 'No results found for that search.'},
    'gravar': {'pt': 'Gravar', 'en': 'Save'},
    'cancelar': {'pt': 'Cancelar', 'en': 'Cancel'},
    'apagar': {'pt': 'Apagar', 'en': 'Delete'},
    'descricaoExemplo': {'pt': 'Descrição (ex: Renda, PPR)', 'en': 'Description (e.g. Rent, PPR)'},
    'gerirCategoriasTitulo': {'pt': 'Gerir Categorias', 'en': 'Manage Categories'},
    'categoriaGeralNaoApaga': {'pt': 'A categoria "Geral" não pode ser apagada.', 'en': 'The "General" category cannot be deleted.'},
    'restauradosSucesso': {'pt': 'movimentos restaurados com sucesso!', 'en': 'transactions restored successfully!'},
    'erroImportar': {'pt': 'Erro ao importar o ficheiro.', 'en': 'Error importing file.'},
    'erroExportar': {'pt': 'Erro ao exportar o ficheiro.', 'en': 'Error exporting file.'},
    'backupFinancas': {'pt': 'Backup das Minhas Finanças', 'en': 'My Finances Backup'},
    'idiomaApp': {'pt': 'Idioma da App', 'en': 'App Language'},
    'portugues': {'pt': 'Português', 'en': 'Portuguese'},
    'english': {'pt': 'Inglês', 'en': 'English'},
    'contasFixasPendentes': {'pt': 'em contas fixas pendentes', 'en': 'in pending fixed accounts'},
    'contaFixaNoCiclo': {'pt': 'Esta conta está agendada para o dia {dia} do ciclo atual.', 'en': 'This account is scheduled for day {dia} in the current cycle.'},
    'perguntaCicloAtual': {'pt': 'Queres que ela seja adicionada já neste ciclo ou apenas no próximo?', 'en': 'Do you want to add it this cycle or only start from next cycle?'},
    'adicionarNesteCiclo': {'pt': 'Adicionar neste ciclo', 'en': 'Add this cycle'},
    'comecarProximoCiclo': {'pt': 'Começar no próximo ciclo', 'en': 'Start next cycle'},
    'gastosCategoria': {'pt': 'Gastos em {categoria}', 'en': 'Expenses in {category}'},
    'semGastosCategoria': {'pt': 'Sem gastos nesta categoria neste ciclo.', 'en': 'No expenses in this category this cycle.'},
    'totalGasto': {'pt': 'Total gasto', 'en': 'Total spent'},
    // ===== PERFIS =====
    'gestaoPerfis': {'pt': 'Gerir Perfis', 'en': 'Manage Profiles'},
    'trocarPerfil': {'pt': 'Trocar de Perfil', 'en': 'Switch Profile'},
    'escolherPerfil': {'pt': 'Quem está a usar?', 'en': 'Who is using it?'},
    'novoPerfil': {'pt': 'Novo Perfil', 'en': 'New Profile'},
    'editarPerfil': {'pt': 'Editar Perfil', 'en': 'Edit Profile'},
    'nomeDoPerfil': {'pt': 'Nome do perfil', 'en': 'Profile name'},
    'criar': {'pt': 'Criar', 'en': 'Create'},
    'eliminarPerfil': {'pt': 'Eliminar Perfil', 'en': 'Delete Profile'},
    'confirmarEliminarPerfil': {'pt': 'Eliminar o perfil "{nome}" e TODOS os seus dados?\nEsta ação é irreversível. Exporta um backup antes se necessário.', 'en': 'Delete profile "{nome}" and ALL its data?\nThis action is irreversible. Export a backup first if needed.'},
    'perfilDuplicado': {'pt': 'Já existe um perfil com esse nome.', 'en': 'A profile with this name already exists.'},
    'erroSelecionarPerfil': {'pt': 'Erro ao selecionar o perfil.', 'en': 'Error selecting profile.'},
    'perfilCriado': {'pt': 'Perfil criado!', 'en': 'Profile created!'},
    'perfilEliminado': {'pt': 'Perfil eliminado.', 'en': 'Profile deleted.'},
    'ultimoPerfil': {'pt': 'Não podes eliminar o único perfil.', 'en': 'You cannot delete the only profile.'},
    'escolherAvatar': {'pt': 'Avatar', 'en': 'Avatar'},
    'escolherCorPerfil': {'pt': 'Cor do perfil', 'en': 'Profile color'},
    'importarParaPerfil': {'pt': 'Será importado para o perfil:', 'en': 'Will be imported to profile:'},
    'avisoSubstituicao': {'pt': 'ATENÇÃO: Os dados atuais deste perfil serão substituídos pelo conteúdo do backup.', 'en': 'WARNING: The current data of this profile will be replaced by the backup content.'},
    'importar': {'pt': 'Importar', 'en': 'Import'},
    'novaVersaoDisponivel': {'pt': 'Nova versão disponível!', 'en': 'New version available!'},
    'versaoDisponivel': {'pt': 'Versão', 'en': 'Version'},
    'atualizarAgora': {'pt': 'Atualizar Agora', 'en': 'Update Now'},
    'maisTarde': {'pt': 'Mais Tarde', 'en': 'Later'},
    'aDescarregar': {'pt': 'A descarregar atualização…', 'en': 'Downloading update…'},
    'aInstalar': {'pt': 'A instalar…', 'en': 'Installing…'},
    'versaoAtualizada': {'pt': 'A app já está atualizada.', 'en': 'The app is already up to date.'},
    'erroAtualizar': {'pt': 'Erro ao verificar atualizações.', 'en': 'Error checking for updates.'},
    'verificarAtualizacoes': {'pt': 'Verificar Atualizações', 'en': 'Check for Updates'},
    'versaoAtual': {'pt': 'Versão atual', 'en': 'Current version'},
    'novidades': {'pt': 'Novidades', 'en': "What's new"},
    'pinPerfil': {'pt': 'PIN do Perfil', 'en': 'Profile PIN'},
    'introduzirPin': {'pt': 'Introduz o PIN de 4 dígitos', 'en': 'Enter the 4-digit PIN'},
    'pinErrado': {'pt': 'PIN incorreto.', 'en': 'Incorrect PIN.'},
    'pinBloqueado': {'pt': 'Demasiadas tentativas. Aguarda {segundos}s.', 'en': 'Too many attempts. Wait {seconds}s.'},
    'definirPin': {'pt': 'Definir PIN', 'en': 'Set PIN'},
    'alterarPin': {'pt': 'Alterar PIN', 'en': 'Change PIN'},
    'removerPin': {'pt': 'Remover PIN', 'en': 'Remove PIN'},
    'pinAtivo': {'pt': 'PIN ativo', 'en': 'PIN active'},
    'semPin': {'pt': 'Sem PIN', 'en': 'No PIN'},
    'pinInvalido': {'pt': 'O PIN deve ter exatamente 4 dígitos.', 'en': 'PIN must have exactly 4 digits.'},
    'perfilAtivoLabel': {'pt': 'Ativo', 'en': 'Active'},
    'ok': {'pt': 'OK', 'en': 'OK'},
    // ===== VALIDAÇÃO / CONFIRMAÇÕES =====
    'movimentoAutomaticoNaoEditavel': {'pt': 'Este movimento é gerado automaticamente (Saldo anterior) e não pode ser editado nem apagado.', 'en': 'This transaction is generated automatically (Previous Balance) and cannot be edited or deleted.'},
    'confirmarApagarMovimento': {'pt': 'Tem a certeza que quer apagar este movimento?', 'en': 'Are you sure you want to delete this transaction?'},
    'diaInvalido': {'pt': 'Dia inválido: introduza um número entre 1 e 31.', 'en': 'Invalid day: enter a number between 1 and 31.'},
    'descricaoObrigatoria': {'pt': 'Introduza uma descrição.', 'en': 'Enter a description.'},
    'categoriaVazia': {'pt': 'Introduza o nome da categoria.', 'en': 'Enter the category name.'},
    'categoriaDuplicada': {'pt': 'Já existe uma categoria com esse nome.', 'en': 'A category with that name already exists.'},
    'categoriaProtegidaNaoApaga': {'pt': 'Esta categoria é protegida e não pode ser apagada.', 'en': 'This category is protected and cannot be deleted.'},
    'confirmarApagarCategoria': {'pt': 'Apagar a categoria "{categoria}"?', 'en': 'Delete the category "{categoria}"?'},
    'confirmarApagarContaFixa': {'pt': 'Apagar esta conta fixa?', 'en': 'Delete this recurring item?'},
    'erroCarregarDados': {'pt': 'Erro ao carregar os dados.', 'en': 'Error loading data.'},
    'erroGuardar': {'pt': 'Erro ao guardar. Tente novamente.', 'en': 'Error saving. Please try again.'},
    'aImportar': {'pt': 'A importar backup…', 'en': 'Importing backup…'},
    'backupTransacoesIgnoradas': {'pt': 'Movimentos inválidos ignorados na exportação: {n}.', 'en': 'Invalid transactions skipped on export: {n}.'},
    'backupRestauradoAvisoDefinicoes': {'pt': 'Dados restaurados, mas não foi possível aplicar as definições.', 'en': 'Data restored, but settings could not be applied.'},
  };

  String _t(String key) => _translations[key]?[lang] ?? _translations[key]?['pt'] ?? key;

  String get appTitle => _t('appTitle');
  String get saldoAtual => _t('saldoAtual');
  String get previstoFinal => _t('previstoFinal');
  String get receitasLabel => _t('receitas');
  String get despesasLabel => _t('despesas');
  String get poupado => _t('poupado');
  String get meuMealheiro => _t('meuMealheiro');
  String get poupadoDesdeInicio => _t('poupadoDesdeInicio');
  String get despesasPorCategoria => _t('despesasPorCategoria');
  String get orcamentos => _t('orcamentos');
  String get semOrcamentos => _t('semOrcamentos');
  String get semLimiteDefinido => _t('semLimiteDefinido');
  String get disponivel => _t('disponivel');
  String get excedido => _t('excedido');
  String get resumo => _t('resumo');
  String get tabDespesas => _t('tabDespesas');
  String get tabReceitas => _t('tabReceitas');
  String get tabPoupanca => _t('tabPoupanca');
  String get contasFixasPoupancas => _t('contasFixasPoupancas');
  String get gerirCategorias => _t('gerirCategorias');
  String get diaInicioMes => _t('diaInicioMes');
  String get atualmenteDia => _t('atualmenteDia');
  String get ajustarMealheiroInicial => _t('ajustarMealheiroInicial');
  String get modoPrivacidade => _t('modoPrivacidade');
  String get ativoLabel => _t('ativo');
  String get inativoLabel => _t('inativo');
  String get exportarBackup => _t('exportarBackup');
  String get restaurarBackup => _t('restaurarBackup');
  String get escolherCor => _t('escolherCor');
  String get diaPagamento => _t('diaPagamento');
  String get mealheiroInicial => _t('mealheiroInicial');
  String get mealheiroIntro => _t('mealheiroIntro');
  String get valorGuardado => _t('valorGuardado');
  String get novoMovimento => _t('novoMovimento');
  String get editarMovimento => _t('editarMovimento');
  String get tipoLabel => _t('tipo');
  String get categoriaLabel => _t('categoria');
  String get descricaoLabel => _t('descricao');
  String get valorLabel => _t('valor');
  String get diaPagamentoLabel => _t('diaPagamento2');
  String get repetirTodosMeses => _t('repetirTodosMeses');
  String get gravarMovimento => _t('gravarMovimento');
  String get guardarAlteracoes => _t('guardarAlteracoes');
  String get movimentoApagado => _t('movimentoApagado');
  String get novaCategoria => _t('novaCategoria');
  String get adicionar => _t('adicionar');
  String get tocarParaDefinirLimite => _t('tocarParaDefinirLimite');
  String get orcamento => _t('orcamento');
  String get limiteMensal => _t('limiteMensal');
  String get limiteAtual => _t('limiteAtual');
  String get semLimite => _t('semLimite');
  String get novaRegra => _t('novaRegra');
  String get editarContaFixa => _t('editarContaFixa');
  String get poupancaAutomatica => _t('poupancaAutomatica');
  String get deCadaMes => _t('deCadaMes');
  String get gravarRegra => _t('gravarRegra');
  String get contaFixaApagada => _t('contaFixaApagada');
  String get semMovimentosFixos => _t('semMovimentosFixos');
  String get diaDoMes => _t('diaDoMes');
  String get recorrenteMensal => _t('recorrenteMensal');
  String get dataEspecifica => _t('dataEspecifica');
  String get selecionarData => _t('selecionarData');
  String get nenhumaDataSelecionada => _t('nenhumaDataSelecionada');
  String get dataLabel => _t('dataLabel');
  String get cicloLabel => _t('cicloLabel');
  String get pesquisarEm => _t('pesquisarEm');
  String get transferencia => _t('transferencia');
  String get tipoPoupancaLabel => _t('tipoPoupancaLabel');
  String get tipoRetirarPoupancaLabel => _t('tipoRetirarPoupancaLabel');
  String get ajudaPoupanca => _t('ajudaPoupanca');
  String get ajudaRetirarPoupanca => _t('ajudaRetirarPoupanca');
  String get nenhumaResultado => _t('nenhumResultado');
  String get semRegistos => _t('semRegistos');
  String get nesteCiclo => _t('nesteCiclo');
  String get gravar => _t('gravar');
  String get cancelar => _t('cancelar');
  String get apagar => _t('apagar');
  String get descricaoExemplo => _t('descricaoExemplo');
  String get gerirCategoriasTitulo => _t('gerirCategoriasTitulo');
  String get categoriaGeralNaoApaga => _t('categoriaGeralNaoApaga');
  String get restauradosSucesso => _t('restauradosSucesso');
  String get erroImportar => _t('erroImportar');
  String get erroExportar => _t('erroExportar');
  String get backupFinancas => _t('backupFinancas');
  String get idiomaApp => _t('idiomaApp');
  String get portugues => _t('portugues');
  String get english => _t('english');
  String get contasFixasPendentes => _t('contasFixasPendentes');
  String contaFixaNoCiclo(int dia) => _t('contaFixaNoCiclo').replaceAll('{dia}', dia.toString());
  String get perguntaCicloAtual => _t('perguntaCicloAtual');
  String get adicionarNesteCiclo => _t('adicionarNesteCiclo');
  String get comecarProximoCiclo => _t('comecarProximoCiclo');
  String gastosCategoria(String categoria) => _t('gastosCategoria').replaceAll('{categoria}', categoria);
  String get semGastosCategoria => _t('semGastosCategoria');
  String get totalGasto => _t('totalGasto');
  String get gestaoPerfis => _t('gestaoPerfis');
  String get trocarPerfil => _t('trocarPerfil');
  String get escolherPerfil => _t('escolherPerfil');
  String get novoPerfil => _t('novoPerfil');
  String get editarPerfil => _t('editarPerfil');
  String get nomeDoPerfil => _t('nomeDoPerfil');
  String get criar => _t('criar');
  String get eliminarPerfil => _t('eliminarPerfil');
  String confirmarEliminarPerfil(String nome) => _t('confirmarEliminarPerfil').replaceAll('{nome}', nome);
  String get perfilDuplicado => _t('perfilDuplicado');
  String get erroSelecionarPerfil => _t('erroSelecionarPerfil');
  String get perfilCriado => _t('perfilCriado');
  String get perfilEliminado => _t('perfilEliminado');
  String get ultimoPerfil => _t('ultimoPerfil');
  String get escolherAvatar => _t('escolherAvatar');
  String get escolherCorPerfil => _t('escolherCorPerfil');
  String get importarParaPerfil => _t('importarParaPerfil');
  String get avisoSubstituicao => _t('avisoSubstituicao');
  String get importar => _t('importar');
  String get novaVersaoDisponivel => _t('novaVersaoDisponivel');
  String get versaoDisponivel => _t('versaoDisponivel');
  String get atualizarAgora => _t('atualizarAgora');
  String get maisTarde => _t('maisTarde');
  String get aDescarregar => _t('aDescarregar');
  String get aInstalar => _t('aInstalar');
  String get versaoAtualizada => _t('versaoAtualizada');
  String get erroAtualizar => _t('erroAtualizar');
  String get verificarAtualizacoes => _t('verificarAtualizacoes');
  String get versaoAtual => _t('versaoAtual');
  String get novidades => _t('novidades');
  String get pinPerfil => _t('pinPerfil');
  String get introduzirPin => _t('introduzirPin');
  String get pinErrado => _t('pinErrado');
  String pinBloqueado(int segundos) => _t('pinBloqueado').replaceAll('{segundos}', segundos.toString());
  String get definirPin => _t('definirPin');
  String get alterarPin => _t('alterarPin');
  String get removerPin => _t('removerPin');
  String get pinAtivo => _t('pinAtivo');
  String get semPin => _t('semPin');
  String get pinInvalido => _t('pinInvalido');
  String get perfilAtivoLabel => _t('perfilAtivoLabel');
  String get ok => _t('ok');
  String get movimentoAutomaticoNaoEditavel => _t('movimentoAutomaticoNaoEditavel');
  String get confirmarApagarMovimento => _t('confirmarApagarMovimento');
  String get diaInvalido => _t('diaInvalido');
  String get descricaoObrigatoria => _t('descricaoObrigatoria');
  String get categoriaVazia => _t('categoriaVazia');
  String get categoriaDuplicada => _t('categoriaDuplicada');
  String get categoriaProtegidaNaoApaga => _t('categoriaProtegidaNaoApaga');
  String confirmarApagarCategoria(String categoria) => _t('confirmarApagarCategoria').replaceAll('{categoria}', categoria);
  String get confirmarApagarContaFixa => _t('confirmarApagarContaFixa');
  String get erroCarregarDados => _t('erroCarregarDados');
  String get erroGuardar => _t('erroGuardar');
  String get aImportar => _t('aImportar');
  String backupTransacoesIgnoradas(int n) => _t('backupTransacoesIgnoradas').replaceAll('{n}', n.toString());
  String get backupRestauradoAvisoDefinicoes => _t('backupRestauradoAvisoDefinicoes');

  String traduzirTipo(String tipoBD) {
    switch (tipoBD) {
      case 'Despesa':
        return lang == 'pt' ? 'Despesa' : 'Expense';
      case 'Receita':
        return lang == 'pt' ? 'Receita' : 'Income';
      case 'Poupança':
        return lang == 'pt' ? 'Poupança' : 'Savings';
      case 'Retirar Poupança':
        return lang == 'pt' ? 'Retirar Poupança' : 'Withdraw Savings';
      default:
        return tipoBD;
    }
  }

  /// Rótulo de apresentação (UI) para um tipo guardado na BD.
  ///
  /// Os valores internos/BD/CSV continuam a ser exatamente 'Poupança' e
  /// 'Retirar Poupança'. Apenas a apresentação ao utilizador é ajustada para
  /// deixar claro que são transferências de/para o Mealheiro.
  String tipoDisplayLabel(String tipoBD) {
    switch (tipoBD) {
      case 'Despesa':
        return lang == 'pt' ? 'Despesa' : 'Expense';
      case 'Receita':
        return lang == 'pt' ? 'Receita' : 'Income';
      case 'Poupança':
        return tipoPoupancaLabel;
      case 'Retirar Poupança':
        return tipoRetirarPoupancaLabel;
      default:
        return tipoBD;
    }
  }

  /// Rótulos de apresentação alinhados por índice com [tiposTransacao].
  List<String> get tiposDisplay =>
      tiposTransacao.map(tipoDisplayLabel).toList(growable: false);

  /// Texto de ajuda contextual para tipos de transferência com o Mealheiro.
  ///
  /// Devolve null para tipos que não movimentam o Mealheiro.
  String? ajudaParaTipo(String tipoBD) {
    switch (tipoBD) {
      case 'Poupança':
        return ajudaPoupanca;
      case 'Retirar Poupança':
        return ajudaRetirarPoupanca;
      default:
        return null;
    }
  }

  List<String> get tiposTransacao => ['Despesa', 'Receita', 'Poupança', 'Retirar Poupança'];

  List<String> get tiposTraduzidos {
    if (lang == 'en') {
      return ['Expense', 'Income', 'Savings', 'Withdraw Savings'];
    }
    return ['Despesa', 'Receita', 'Poupança', 'Retirar Poupança'];
  }

  String traduzirParaBD(String traduzido) {
    if (lang == 'en') {
      switch (traduzido) {
        case 'Expense':
          return 'Despesa';
        case 'Income':
          return 'Receita';
        case 'Savings':
          return 'Poupança';
        case 'Withdraw Savings':
          return 'Retirar Poupança';
        default:
          return traduzido;
      }
    }
    return traduzido;
  }

  String tipoParaDropdown(String bd) {
    final idx = tiposTransacao.indexOf(bd);
    if (idx >= 0 && idx < tiposTraduzidos.length) return tiposTraduzidos[idx];
    return bd;
  }

  String tipoDeDropdown(String dropdown) {
    final idx = tiposTraduzidos.indexOf(dropdown);
    if (idx >= 0 && idx < tiposTransacao.length) return tiposTransacao[idx];
    return dropdown;
  }

  static const Map<String, Map<String, String>> _categoriasTraducoes = {
    'Geral': {'pt': 'Geral', 'en': 'General'},
    'Saldo anterior': {'pt': 'Saldo anterior', 'en': 'Previous balance'},
    'Supermercado': {'pt': 'Supermercado', 'en': 'Groceries'},
    'Habitação': {'pt': 'Habitação', 'en': 'Housing'},
    'Veículo': {'pt': 'Veículo', 'en': 'Vehicle'},
    'Restauração': {'pt': 'Restauração', 'en': 'Dining'},
    'Lazer': {'pt': 'Lazer', 'en': 'Leisure'},
    'Saúde': {'pt': 'Saúde', 'en': 'Health'},
    'Compras': {'pt': 'Compras', 'en': 'Shopping'},
    'Ordenado': {'pt': 'Ordenado', 'en': 'Salary'},
  };

  String traduzirCategoria(String catBD) {
    return _categoriasTraducoes[catBD]?[lang] ?? catBD;
  }

  String categoriaParaBD(String traduzida) {
    for (var entry in _categoriasTraducoes.entries) {
      if (entry.value[lang] == traduzida) return entry.key;
    }
    return traduzida;
  }

  static const Map<String, List<String>> _meses = {
    'pt': ['Jan', 'Fev', 'Mar', 'Abr', 'Mai', 'Jun', 'Jul', 'Ago', 'Set', 'Out', 'Nov', 'Dez'],
    'en': ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
  };

  List<String> get meses => _meses[lang] ?? _meses['pt']!;
}

class L10nDelegate extends LocalizationsDelegate<L10n> {
  const L10nDelegate();

  @override
  bool isSupported(Locale locale) => ['pt', 'en'].contains(locale.languageCode);

  @override
  Future<L10n> load(Locale locale) async => L10n(locale.languageCode);

  @override
  bool shouldReload(L10nDelegate old) => false;
}