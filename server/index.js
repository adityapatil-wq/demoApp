import cors from 'cors';
import express from 'express';
import { MongoClient, ObjectId } from 'mongodb';

const PORT = Number(process.env.PORT) || 3000;
const MONGO_URL = process.env.MONGO_URL || 'mongodb://localhost:27017';
const DB_NAME = process.env.DB_NAME || 'To-do-app';
const MAX_TITLE_LENGTH = 200;

const client = new MongoClient(MONGO_URL);
await client.connect();
const todos = client.db(DB_NAME).collection('todos');

const app = express();
app.use(cors());
app.use(express.json({ limit: '10kb' }));

// Wraps async handlers so rejected promises reach the error handler.
const wrap = (fn) => (req, res, next) => fn(req, res, next).catch(next);

const toJson = (doc) => ({
  id: doc._id.toString(),
  title: doc.title,
  done: doc.done,
});

const parseId = (value) =>
  /^[a-f\d]{24}$/i.test(value) ? new ObjectId(value) : null;

const cleanTitle = (value) => {
  if (typeof value !== 'string') return null;
  const title = value.trim();
  return title.length > 0 && title.length <= MAX_TITLE_LENGTH ? title : null;
};

app.get(
  '/health',
  wrap(async (_req, res) => {
    await client.db(DB_NAME).command({ ping: 1 });
    res.json({ status: 'ok' });
  }),
);

// List
app.get(
  '/todos',
  wrap(async (_req, res) => {
    const docs = await todos.find().sort({ createdAt: -1 }).toArray();
    res.json(docs.map(toJson));
  }),
);

// Create
app.post(
  '/todos',
  wrap(async (req, res) => {
    const title = cleanTitle(req.body?.title);
    if (!title) {
      return res
        .status(400)
        .json({ error: `title is required (1-${MAX_TITLE_LENGTH} characters)` });
    }
    const doc = { title, done: false, createdAt: new Date() };
    const { insertedId } = await todos.insertOne(doc);
    res.status(201).json(toJson({ ...doc, _id: insertedId }));
  }),
);

// Update (title and/or done)
app.put(
  '/todos/:id',
  wrap(async (req, res) => {
    const id = parseId(req.params.id);
    if (!id) return res.status(400).json({ error: 'invalid id' });

    const changes = {};
    if ('title' in (req.body ?? {})) {
      const title = cleanTitle(req.body.title);
      if (!title) {
        return res.status(400).json({
          error: `title must be 1-${MAX_TITLE_LENGTH} characters`,
        });
      }
      changes.title = title;
    }
    if ('done' in (req.body ?? {})) {
      if (typeof req.body.done !== 'boolean') {
        return res.status(400).json({ error: 'done must be a boolean' });
      }
      changes.done = req.body.done;
    }
    if (Object.keys(changes).length === 0) {
      return res.status(400).json({ error: 'nothing to update' });
    }

    const updated = await todos.findOneAndUpdate(
      { _id: id },
      { $set: changes },
      { returnDocument: 'after' },
    );
    if (!updated) return res.status(404).json({ error: 'not found' });
    res.json(toJson(updated));
  }),
);

// Delete
app.delete(
  '/todos/:id',
  wrap(async (req, res) => {
    const id = parseId(req.params.id);
    if (!id) return res.status(400).json({ error: 'invalid id' });

    const { deletedCount } = await todos.deleteOne({ _id: id });
    if (deletedCount === 0) return res.status(404).json({ error: 'not found' });
    res.status(204).end();
  }),
);

app.use((_req, res) => res.status(404).json({ error: 'not found' }));

// eslint-disable-next-line no-unused-vars
app.use((err, _req, res, _next) => {
  if (err?.type === 'entity.parse.failed') {
    return res.status(400).json({ error: 'invalid JSON' });
  }
  console.error(err);
  res.status(500).json({ error: 'internal server error' });
});

const server = app.listen(PORT, () => {
  console.log(`API listening on port ${PORT}`);
});

const shutdown = async () => {
  server.close();
  await client.close();
  process.exit(0);
};
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
