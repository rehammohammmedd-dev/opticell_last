const express = require('express');
const cors = require('cors');
const { MongoClient } = require('mongodb');

// Optional dotenv support for local development. In production, set env vars in the platform.
try {
  require('dotenv').config();
} catch (_) {}

const app = express();
const port = process.env.PORT ? Number(process.env.PORT) : 3000;

// Environment-configurable values
const MONGODB_URI = process.env.MONGODB_URI || '';
const DB_NAME = process.env.MONGODB_DB || 'opticell_db';
const SENSOR_COLLECTION = process.env.SENSOR_COLLECTION || 'sensor_readings';
const DEFAULT_LIMIT = Number(process.env.DEFAULT_LIMIT) || 100;

app.use(cors());
app.use(express.json());

if (!MONGODB_URI) {
  console.error('MONGODB_URI is not set. Set it via environment variables.');
}

// Normalize a sensor_readings document into the Flutter report model
function normalizeReading(doc) {
  const data = doc.data || {};
  const temperature = Number(data.temprature ?? data.temperature ?? 0);
  const pressure = Number(data.pressure ?? 0);
  const humidity = Number(data.humidity ?? 0);
  const gasQuality = Number(data.gas_quality ?? data.gasQuality ?? 0);
  const timestamp = doc.timestamp ?? doc.createdAt ?? new Date().toISOString();

  // Status rules (per requirement):
  // temperature > 70 -> critical
  // temperature > 50 -> warning
  // otherwise -> normal
  let status = 'normal';
  if (temperature > 70) status = 'critical';
  else if (temperature > 50) status = 'warning';

  return {
    id: String(doc._id),
    title: `Sensor ${doc.sensorId ?? 'unknown'}`,
    sensorId: doc.sensorId ?? null,
    dateTime: timestamp,
    status,
    temperature,
    pressure,
    humidity,
    gasQuality,
    description: `Humidity ${humidity}% · Gas ${gasQuality}`,
  };
}

// MongoDB client and helpers
let mongoClient;
async function connectMongo() {
  if (!MONGODB_URI) throw new Error('MONGODB_URI not provided');
  mongoClient = new MongoClient(MONGODB_URI, { maxPoolSize: 20 });
  await mongoClient.connect();
  console.log('Connected to MongoDB');
  return mongoClient.db(DB_NAME);
}

// Graceful shutdown
async function shutdown(server) {
  console.log('Shutting down...');
  try {
    if (mongoClient) await mongoClient.close();
    if (server) server.close(() => process.exit(0));
  } catch (err) {
    console.error('Error during shutdown', err);
    process.exit(1);
  }
}

process.on('SIGINT', () => shutdown());
process.on('SIGTERM', () => shutdown());

// Health check
app.get('/health', async (req, res) => {
  try {
    const db = mongoClient ? mongoClient.db(DB_NAME) : null;
    const ok = db ? await db.admin().ping() : { ok: 0 };
    res.json({ status: 'ok', mongo: ok });
  } catch (err) {
    res.status(500).json({ status: 'error', error: String(err) });
  }
});

// REST: GET /api/reports?limit=100&sensorId=1
app.get('/api/reports', async (req, res) => {
  try {
    if (!mongoClient) await connectMongo();
    const db = mongoClient.db(DB_NAME);
    const coll = db.collection(SENSOR_COLLECTION);

    const limit = Math.max(0, Math.min(DEFAULT_LIMIT, Number(req.query.limit ?? DEFAULT_LIMIT)));
    const sensorId = req.query.sensorId ? Number(req.query.sensorId) : undefined;
    const filter = sensorId !== undefined ? { sensorId } : {};

    const docs = await coll.find(filter).sort({ timestamp: -1 }).limit(limit).toArray();
    const payload = docs.map(normalizeReading);
    // Always return array (empty if no data) — no Firestore fallback
    res.json(payload);
  } catch (err) {
    console.error('GET /api/reports error', err);
    res.status(500).json({ error: 'Internal server error' });
  }
});

// SSE: stream single-update arrays on collection change. Also sends an initial snapshot.
app.get('/api/reports/stream', async (req, res) => {
  try {
    if (!mongoClient) await connectMongo();
    const db = mongoClient.db(DB_NAME);
    const coll = db.collection(SENSOR_COLLECTION);

    const sensorId = req.query.sensorId ? Number(req.query.sensorId) : undefined;
    const filter = sensorId !== undefined ? { sensorId } : {};

    res.setHeader('Content-Type', 'text/event-stream');
    res.setHeader('Cache-Control', 'no-cache');
    res.setHeader('Connection', 'keep-alive');
    res.flushHeaders && res.flushHeaders();

    // send a comment newline to establish the stream
    res.write(': connected\n\n');

    // Send initial recent snapshot (last N)
    const initial = await coll.find(filter).sort({ timestamp: -1 }).limit(DEFAULT_LIMIT).toArray();
    const initialPayload = JSON.stringify(initial.map(normalizeReading));
    res.write(`data: ${initialPayload}\n\n`);

    // Build change stream pipeline
    const pipeline = [];
    if (sensorId !== undefined) pipeline.push({ $match: { 'fullDocument.sensorId': sensorId } });

    const changeStream = coll.watch(pipeline, { fullDocument: 'updateLookup' });

    const onChange = change => {
      try {
        if (!change.fullDocument) return; // skip deletes without full doc
        const normalized = normalizeReading(change.fullDocument);
        const payload = JSON.stringify([normalized]);
        res.write(`data: ${payload}\n\n`);
      } catch (err) {
        console.error('Error processing change stream event', err);
      }
    };

    changeStream.on('change', onChange);
    changeStream.on('error', err => {
      console.error('Change stream error', err);
      try { res.write(`event: error\ndata: ${JSON.stringify({ error: 'change stream error' })}\n\n`); } catch(e){}
    });

    // Clean up when client disconnects
    req.on('close', async () => {
      try {
        changeStream.removeListener('change', onChange);
        await changeStream.close();
      } catch (err) {
        // ignore
      }
    });
  } catch (err) {
    console.error('SSE endpoint error', err);
    res.status(500).end();
  }
});

// Start server
const server = app.listen(port, () => {
  console.log(`Opticell backend server running on port ${port}`);
});

// Ensure shutdown closes server and mongo
process.on('SIGINT', () => shutdown(server));
process.on('SIGTERM', () => shutdown(server));
