class AiAssistantCache {
  AiAssistantCache({this.maxEntries = 200});

  final int maxEntries;
  final Map<String, String> _text = <String, String>{};
  final Map<String, List<String>> _list = <String, List<String>>{};

  String? getText(String key) => _text[key];

  void setText(String key, String value) {
    _text[key] = value;
    _trim(_text);
  }

  List<String>? getList(String key) {
    final List<String>? value = _list[key];
    return value == null ? null : List<String>.from(value);
  }

  void setList(String key, List<String> value) {
    _list[key] = List<String>.from(value);
    _trim(_list);
  }

  void _trim<V>(Map<String, V> map) {
    while (map.length > maxEntries) {
      map.remove(map.keys.first);
    }
  }
}
