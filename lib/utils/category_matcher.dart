/// Pure helpers for strict automatic category matching by keyword.
///
/// A keyword matches a description only when the keyword tokens (normalized:
/// lowercase, diacritics stripped, punctuation turned into separators) are
/// exactly the first N tokens of the description. This prevents substring
/// false positives such as "sol" in "consola", "mar" in "marido",
/// "sem" in "rsem" or "rsem" in "café rsem".
const Map<String, String> _diacriticMap = <String, String>{
  'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a',
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
  'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
  'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
  'ç': 'c', 'ñ': 'n', 'ý': 'y', 'ÿ': 'y',
};

const Set<String> _learningStopwords = <String>{
  'a', 'o', 'e', 'de', 'da', 'do', 'das', 'dos', 'em', 'no', 'na',
  'nos', 'nas', 'para', 'por', 'com', 'sem', 'que', 'ao', 'aos',
  'as', 'um', 'uma', 'uns', 'umas', 'se', 'ou', 'meu', 'minha',
  'meus', 'minhas', 'seu', 'sua', 'seus', 'suas', 'mais', 'menos',
  'muito', 'pouco', 'ja', 'nao', 'sim', 'como', 'quando', 'onde',
};

final RegExp _onlyDigits = RegExp(r'^[0-9]+$');

bool _isAsciiAlphanumeric(int codeUnit) {
  return (codeUnit >= 0x30 && codeUnit <= 0x39) ||
      (codeUnit >= 0x61 && codeUnit <= 0x7A);
}

/// Lowercases, strips Portuguese/Latin diacritics, replaces any
/// non-alphanumeric character with a space and collapses whitespace.
String normalize(String input) {
  final mapped = StringBuffer();
  for (final rune in input.toLowerCase().runes) {
    final char = String.fromCharCode(rune);
    mapped.write(_diacriticMap[char] ?? char);
  }

  final normalized = StringBuffer();
  var needsSpace = false;
  for (final codeUnit in mapped.toString().codeUnits) {
    if (_isAsciiAlphanumeric(codeUnit)) {
      if (needsSpace && normalized.isNotEmpty) normalized.write(' ');
      needsSpace = false;
      normalized.writeCharCode(codeUnit);
    } else {
      needsSpace = true;
    }
  }
  return normalized.toString();
}

/// Normalized, non-empty whitespace-delimited tokens.
List<String> tokenize(String input) {
  final normalized = normalize(input);
  if (normalized.isEmpty) return const <String>[];
  return normalized.split(' ');
}

/// Category rule backed by a keyword (may contain multiple words).
class CategoryRule {
  const CategoryRule(this.keyword, this.category);

  final String keyword;
  final String category;
}

/// Returns true when [keyword] tokens are exactly the first N tokens of
/// [description]. No partial-token or mid-phrase matching.
bool matchesRule(String description, String keyword) {
  final descriptionTokens = tokenize(description);
  final keywordTokens = tokenize(keyword);
  if (keywordTokens.isEmpty || descriptionTokens.length < keywordTokens.length) {
    return false;
  }
  for (var i = 0; i < keywordTokens.length; i++) {
    if (descriptionTokens[i] != keywordTokens[i]) return false;
  }
  return true;
}

/// Chooses the most specific matching rule for [description].
///
/// Specificity order: more keyword tokens, then longer normalized keyword,
/// then deterministic lexical order of the normalized keyword. Returns null
/// when there is no match or when the best specificity is tied between
/// different categories (ambiguous, do not guess). Empty/invalid rules are
/// ignored.
String? suggestCategory(String description, Iterable<CategoryRule> rules) {
  final descriptionTokens = tokenize(description);
  if (descriptionTokens.isEmpty) return null;

  _Candidate? best;

  for (final rule in rules) {
    final category = rule.category.trim();
    if (category.isEmpty) continue;

    final keywordTokens = tokenize(rule.keyword);
    if (keywordTokens.isEmpty ||
        keywordTokens.length > descriptionTokens.length) {
      continue;
    }

    var matches = true;
    for (var i = 0; i < keywordTokens.length; i++) {
      if (descriptionTokens[i] != keywordTokens[i]) {
        matches = false;
        break;
      }
    }
    if (!matches) continue;

    final candidate = _Candidate(
      tokenCount: keywordTokens.length,
      normalizedKeyword: keywordTokens.join(' '),
    );

    if (best == null || candidate.compareSpecificity(best) > 0) {
      candidate.categories.add(category);
      best = candidate;
    } else if (candidate.compareSpecificity(best) == 0) {
      best.categories.add(category);
    }
  }

  if (best == null || best.categories.length != 1) return null;
  return best.categories.single;
}

/// Returns the normalized first token to learn as keyword, or null when the
/// description should not be learned (empty, short, numeric or stopword).
String? extractLearningKeyword(String description) {
  final tokens = tokenize(description);
  if (tokens.isEmpty) return null;
  final first = tokens.first;
  if (first.length < 3) return null;
  if (_onlyDigits.hasMatch(first)) return null;
  if (_learningStopwords.contains(first)) return null;
  return first;
}

class _Candidate {
  _Candidate({
    required this.tokenCount,
    required this.normalizedKeyword,
  });

  final int tokenCount;
  final String normalizedKeyword;
  final Set<String> categories = <String>{};

  int compareSpecificity(_Candidate other) {
    if (tokenCount != other.tokenCount) {
      return tokenCount.compareTo(other.tokenCount);
    }
    if (normalizedKeyword.length != other.normalizedKeyword.length) {
      return normalizedKeyword.length.compareTo(other.normalizedKeyword.length);
    }
    return normalizedKeyword.compareTo(other.normalizedKeyword);
  }
}
