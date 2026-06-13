const express = require('express');
const cors = require('cors');
const { MongoClient } = require('mongodb');

// Optional dotenv support for local development. In production, set env vars in the platform.
try {
  require('dotenv').config();
} catch (_) {}

const app = express();
const port = process.env.PORT || 3000;
const host = '0.0.0.0';

// Environment-configurable values
const MONGODB_URI = process.env.MONGODB_URI || '';
const DB_NAME = process.env.MONGODB_DB || 'opticell_db';
const SENSOR_COLLECTION = process.env.SENSOR_COLLECTION || 'sensor_readings';
const DEFAULT_LIMIT = Number(process.env.DEFAULT_LIMIT) || 100;

app.use(cors());
app.use(express.json());

let mongoClient = null;
let mongoDb = null;
let mongoConnected = false;

function normalizeReading(doc) {
  const data = doc.data || {};
  const temperature = Number(data.temprature ?? data.temperature ?? 0);
  const pressure = Number(data.pressure ?? 0);
  const humidity = Number(data.humidity ?? 0);
  const gasQuality = Number(data.gas_quality ?? data.gasQuality ?? 0);
  const timestamp = doc.timestamp ?? doc.createdAt ?? new Date().toISOString();

  let status = 'normal';
  if (temperature > 70) status = 'critical';
  else if (temperature > 50) status = 'warning';

  return {
    id: String(doc._id ?? ''),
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

async function connectMongo() {
  if (mongoConnected && mongoDb) {
    return mongoDb;
  }

  if (!MONGODB_URI) {
    console.log('MONGODB_URI is not configured, running in fallback mode');
    mongoConnected = false;
    mongoDb = null;
    return null;
  }

  if (!mongoClient) {
    mongoClient = new MongoClient(MONGODB_URI, {
      maxPoolSize: 20,
      serverSelectionTimeoutMS: 5000,
      connectTimeoutMS: 10000,
    });
  }

  try {
    await mongoClient.connect();
    mongoDb = mongoClient.db(DB_NAME);
    mongoConnected = true;
    console.log('Mongo Connected', { db: DB_NAME });
  } catch (err) {
    console.log('Mongo Failed - running in fallback mode', err);
    mongoConnected = false;
    mongoDb = null;
  }

  return mongoDb;
}

function getMongoDb() {
  return mongoConnected && mongoDb ? mongoDb : null;
}

async function closeMongo() {
  if (mongoClient) {
    try {
      await mongoClient.close();
    } catch (err) {
      console.error('Error closing MongoDB connection', err);
    }
  }
  mongoClient = null;
  mongoDb = null;
  mongoConnected = false;
}

async function shutdown(server) {
  console.log('Shutting down...');
  try {
    await closeMongo();
    if (server) {
      server.close(() => {
        process.exit(0);
      });
    } else {
      process.exit(0);
    }
  } catch (err) {
    console.error('Error during shutdown', err);
    process.exit(1);
  }
}

process.on('SIGINT', () => shutdown());
process.on('SIGTERM', () => shutdown());
process.on('unhandledRejection', (err) => {
  console.log('UNHANDLED:', err);
});
process.on('uncaughtException', (err) => {
  console.log('UNCAUGHT:', err);
});

function sendJson(res, payload) {
  res.type('application/json');
  res.status(200).json(payload);
}

app.get('/health', async (req, res) => {
  const health = {
    status: 'ok',
    mongo: {
      connected: false,
      db: DB_NAME,
    },
  };

  try {
    const db = getMongoDb();
    if (db) {
      const result = await db.admin().ping();
      health.mongo.connected = true;
      health.mongo.ok = result.ok;
    } else if (MONGODB_URI) {
      try {
        const dbFromConnect = await connectMongo();
        const result = await dbFromConnect.admin().ping();
        health.mongo.connected = true;
        health.mongo.ok = result.ok;
      } catch (err) {
        health.mongo.error = String(err);
      }
    } else {
      health.mongo.error = 'MONGODB_URI not configured';
    }
  } catch (err) {
    health.mongo.error = String(err);
  }

  sendJson(res, health);
});

app.get('/', (req, res) => {
  res.type('text/plain');
  res.status(200).send('Opticell backend is running. Use /health or /api/reports');
});

app.get('/api/reports', async (req, res) => {
  try {
    let db = getMongoDb();
    if (!db && MONGODB_URI) {
      try {
        db = await connectMongo();
      } catch (err) {
        console.error('MongoDB unavailable for /api/reports', err);
      }
    }

    if (!db) {
      return sendJson(res, []);
    }

    const coll = db.collection(SENSOR_COLLECTION);
    const limit = Math.max(0, Math.min(DEFAULT_LIMIT, Number(req.query.limit ?? DEFAULT_LIMIT)));
    const sensorId = req.query.sensorId ? Number(req.query.sensorId) : undefined;
    const filter = sensorId !== undefined ? { sensorId } : {};

    const docs = await coll.find(filter).sort({ timestamp: -1 }).limit(limit).toArray();
    const payload = docs.map(normalizeReading);

    sendJson(res, payload);
  } catch (err) {
    console.error('GET /api/reports error', err);
    sendJson(res, []);
  }
});

app.get('/api/reports/stream', async (req, res) => {
  let db = getMongoDb();
  if (!db && MONGODB_URI) {
    try {
      db = await connectMongo();
    } catch (err) {
      console.error('MongoDB unavailable for stream', err);
    }
  }

  if (!db) {
    res.type('application/json');
    return res.status(200).json({ reports: [], error: 'MongoDB unavailable' });
  }

  const coll = db.collection(SENSOR_COLLECTION);
  const sensorId = req.query.sensorId ? Number(req.query.sensorId) : undefined;
  const filter = sensorId !== undefined ? { sensorId } : {};

  res.setHeader('Content-Type', 'text/event-stream');
  res.setHeader('Cache-Control', 'no-cache');
  res.setHeader('Connection', 'keep-alive');
  res.flushHeaders?.();
  res.write(': connected\n\n');

  const sendStreamEvent = (payload, eventName = 'message') => {
    try {
      if (eventName != 'message') {
        res.write(`event: ${eventName}\n`);
      }
      res.write(`data: ${JSON.stringify(payload)}\n\n`);
    } catch (writeErr) {
      console.error('Error writing SSE payload', writeErr);
    }
  };

  try {
    const initialDocs = await coll.find(filter).sort({ timestamp: -1 }).limit(DEFAULT_LIMIT).toArray();
    initialDocs.map(normalizeReading).forEach((reading) => sendStreamEvent(reading));
  } catch (err) {
    console.error('Error sending initial stream snapshot', err);
    sendStreamEvent({ error: 'Failed to load initial reports' }, 'error');
  }

  const pipeline = [];
  if (sensorId !== undefined) {
    pipeline.push({ $match: { 'fullDocument.sensorId': sensorId } });
  }

  const changeStream = coll.watch(pipeline, { fullDocument: 'updateLookup' });

  const heartbeatTimer = setInterval(() => {
    try {
      res.write(': keep-alive\n\n');
    } catch (writeErr) {
      console.error('Error writing SSE heartbeat', writeErr);
    }
  }, 20000);

  const onChange = (change) => {
    try {
      if (!change.fullDocument) return;
      const normalized = normalizeReading(change.fullDocument);
      sendStreamEvent(normalized);
    } catch (err) {
      console.error('Error processing change stream event', err);
      sendStreamEvent({ error: 'Failed to process change event' }, 'error');
    }
  };

  changeStream.on('change', onChange);
  changeStream.on('error', (err) => {
    console.error('Change stream error', err);
    sendStreamEvent({ error: 'Change stream unavailable' }, 'error');
  });

  req.on('close', async () => {
    try {
      clearInterval(heartbeatTimer);
      changeStream.removeListener('change', onChange);
      await changeStream.close();
    } catch (err) {
      console.error('Error closing change stream', err);
    }
  });
});

app.use((req, res) => {
  res.status(404).json({ error: 'Not found', path: req.originalUrl });
});

app.use((err, req, res, next) => {
  console.error('Unhandled request error', err);
  if (res.headersSent) {
    return next(err);
  }
  sendJson(res, { error: 'Request failed' });
});

const server = app.listen(port, '0.0.0.0', () => {
  console.log('Server running on', port);
});

process.on('SIGINT', () => shutdown(server));
process.on('SIGTERM', () => shutdown(server));
