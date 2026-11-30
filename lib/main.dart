import 'package:flutter/material.dart';

import 'todo_api.dart';

void main() {
  runApp(MainApp());
}

class MainApp extends StatelessWidget {
  MainApp({super.key, TodoApi? api}) : api = api ?? HttpTodoApi();

  final TodoApi api;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'To-Do List',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      home: TodoPage(api: api),
    );
  }
}

class TodoPage extends StatefulWidget {
  const TodoPage({super.key, required this.api});

  final TodoApi api;

  @override
  State<TodoPage> createState() => _TodoPageState();
}

class _TodoPageState extends State<TodoPage> {
  List<Todo> _todos = [];
  bool _loading = true;
  String? _loadError;
  final TextEditingController _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _showError(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error.toString())));
  }

  // Read
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final todos = await widget.api.list();
      if (!mounted) return;
      setState(() {
        _todos = todos;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.toString();
        _loading = false;
      });
    }
  }

  // Create
  Future<void> _addTodo() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    try {
      final todo = await widget.api.create(text);
      if (!mounted) return;
      setState(() => _todos = [todo, ..._todos]);
      _controller.clear();
    } catch (e) {
      _showError(e);
    }
  }

  void _replace(Todo updated) {
    setState(() {
      _todos = [for (final t in _todos) t.id == updated.id ? updated : t];
    });
  }

  // Update (toggle done)
  Future<void> _toggleTodo(Todo todo) async {
    try {
      final updated = await widget.api.update(todo.id, done: !todo.done);
      if (!mounted) return;
      _replace(updated);
    } catch (e) {
      _showError(e);
    }
  }

  // Update (edit title)
  Future<void> _editTodo(Todo todo) async {
    final newTitle = await showDialog<String>(
      context: context,
      builder: (context) => _EditTodoDialog(initialTitle: todo.title),
    );

    final trimmed = newTitle?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed == todo.title) return;
    try {
      final updated = await widget.api.update(todo.id, title: trimmed);
      if (!mounted) return;
      _replace(updated);
    } catch (e) {
      _showError(e);
    }
  }

  // Delete: returns true when the server deleted the task.
  Future<bool> _deleteRemote(Todo todo) async {
    try {
      await widget.api.delete(todo.id);
      return true;
    } catch (e) {
      _showError(e);
      return false;
    }
  }

  void _removeLocal(Todo todo) {
    setState(() => _todos = _todos.where((t) => t.id != todo.id).toList());
  }

  Future<void> _deleteTodo(Todo todo) async {
    if (await _deleteRemote(todo) && mounted) _removeLocal(todo);
  }

  Widget _buildList() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_loadError!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (_todos.isEmpty) {
      return const Center(child: Text('No tasks yet. Add one above!'));
    }
    return ListView.builder(
      itemCount: _todos.length,
      itemBuilder: (context, index) {
        final todo = _todos[index];
        return Dismissible(
          key: ValueKey(todo.id),
          direction: DismissDirection.endToStart,
          background: Container(
            color: Colors.red,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 24),
            child: const Icon(Icons.delete, color: Colors.white),
          ),
          confirmDismiss: (_) => _deleteRemote(todo),
          onDismissed: (_) => _removeLocal(todo),
          child: ListTile(
            leading: Checkbox(
              value: todo.done,
              onChanged: (_) => _toggleTodo(todo),
            ),
            title: Text(
              todo.title,
              style: todo.done
                  ? const TextStyle(
                      decoration: TextDecoration.lineThrough,
                      color: Colors.grey,
                    )
                  : null,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Edit',
                  icon: const Icon(Icons.edit),
                  onPressed: () => _editTodo(todo),
                ),
                IconButton(
                  tooltip: 'Delete',
                  icon: const Icon(Icons.delete),
                  onPressed: () => _deleteTodo(todo),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final remaining = _todos.where((t) => !t.done).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('To-Do List'),
        centerTitle: true,
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('addField'),
                        controller: _controller,
                        decoration: const InputDecoration(
                          hintText: 'Add a new task',
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _addTodo(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      key: const Key('addButton'),
                      onPressed: _addTodo,
                      icon: const Icon(Icons.add),
                      label: const Text('Add'),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _todos.isEmpty
                        ? ''
                        : '$remaining of ${_todos.length} tasks remaining',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
              ),
              Expanded(child: _buildList()),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditTodoDialog extends StatefulWidget {
  const _EditTodoDialog({required this.initialTitle});

  final String initialTitle;

  @override
  State<_EditTodoDialog> createState() => _EditTodoDialogState();
}

class _EditTodoDialogState extends State<_EditTodoDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialTitle);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit task'),
      content: TextField(
        key: const Key('editField'),
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(border: OutlineInputBorder()),
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
