import 'package:demoapp/main.dart';
import 'package:demoapp/todo_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory stand-in for the real backend.
class FakeTodoApi implements TodoApi {
  FakeTodoApi({List<Todo>? initial, this.failList = false})
      : _todos = [...?initial];

  final List<Todo> _todos;
  bool failList;
  int _nextId = 100;

  @override
  Future<List<Todo>> list() async {
    if (failList) throw ApiException('Cannot reach the server');
    return List.of(_todos);
  }

  @override
  Future<Todo> create(String title) async {
    final todo = Todo(id: '${_nextId++}', title: title);
    _todos.insert(0, todo);
    return todo;
  }

  @override
  Future<Todo> update(String id, {String? title, bool? done}) async {
    final index = _todos.indexWhere((t) => t.id == id);
    final old = _todos[index];
    final updated = Todo(
      id: id,
      title: title ?? old.title,
      done: done ?? old.done,
    );
    _todos[index] = updated;
    return updated;
  }

  @override
  Future<void> delete(String id) async {
    _todos.removeWhere((t) => t.id == id);
  }
}

void main() {
  testWidgets('Starts with an empty list', (tester) async {
    await tester.pumpWidget(MainApp(api: FakeTodoApi()));
    await tester.pumpAndSettle();

    expect(find.text('To-Do List'), findsOneWidget);
    expect(find.text('No tasks yet. Add one above!'), findsOneWidget);
  });

  testWidgets('Loads existing tasks from the backend', (tester) async {
    final api = FakeTodoApi(initial: [
      const Todo(id: '1', title: 'Saved task'),
      const Todo(id: '2', title: 'Finished task', done: true),
    ]);
    await tester.pumpWidget(MainApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Saved task'), findsOneWidget);
    expect(find.text('Finished task'), findsOneWidget);
    expect(find.text('1 of 2 tasks remaining'), findsOneWidget);
  });

  testWidgets('Add, complete, edit and delete a task', (tester) async {
    final api = FakeTodoApi();
    await tester.pumpWidget(MainApp(api: api));
    await tester.pumpAndSettle();

    // Add
    await tester.enterText(find.byKey(const Key('addField')), 'Buy milk');
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();
    expect(find.text('Buy milk'), findsOneWidget);
    expect(find.text('1 of 1 tasks remaining'), findsOneWidget);

    // Complete
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(find.text('0 of 1 tasks remaining'), findsOneWidget);

    // Edit
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('editField')), 'Buy bread');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Buy milk'), findsNothing);
    expect(find.text('Buy bread'), findsOneWidget);

    // Delete
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Buy bread'), findsNothing);
    expect(find.text('No tasks yet. Add one above!'), findsOneWidget);
  });

  testWidgets('Swipe left deletes a task', (tester) async {
    final api = FakeTodoApi(initial: [const Todo(id: '1', title: 'Swipe me')]);
    await tester.pumpWidget(MainApp(api: api));
    await tester.pumpAndSettle();

    await tester.drag(find.text('Swipe me'), const Offset(-800, 0));
    await tester.pumpAndSettle();

    expect(find.text('Swipe me'), findsNothing);
    expect(await api.list(), isEmpty);
  });

  testWidgets('Ignores empty input', (tester) async {
    final api = FakeTodoApi();
    await tester.pumpWidget(MainApp(api: api));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('addField')), '   ');
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();

    expect(find.text('No tasks yet. Add one above!'), findsOneWidget);
    expect(await api.list(), isEmpty);
  });

  testWidgets('Shows an error with Retry when the server is down',
      (tester) async {
    final api = FakeTodoApi(failList: true);
    await tester.pumpWidget(MainApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Cannot reach the server'), findsOneWidget);

    api.failList = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('No tasks yet. Add one above!'), findsOneWidget);
  });
}
