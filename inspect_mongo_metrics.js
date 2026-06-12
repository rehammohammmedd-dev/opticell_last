// ⚠️  DEBUG SCRIPT - DO NOT COMMIT TO PRODUCTION
// This script contains hardcoded MongoDB credentials for development debugging only.
// Add to .gitignore before production deployment.
// For production diagnostics, use env vars via process.env.MONGODB_URI

const { MongoClient } = require('mongodb');

const uri = 'mongodb://amohamed0238_db_user:127124t1123128312@ac-hdayv07-shard-00-00.cwxvi7c.mongodb.net:27017,ac-hdayv07-shard-00-01.cwxvi7c.mongodb.net:27017,ac-hdayv07-shard-00-02.cwxvi7c.mongodb.net:27017/opticell_db?ssl=true&replicaSet=atlas-bryk1f-shard-0&authSource=admin&retryWrites=true&w=majority&appName=opticell';

async function analyzeMetrics() {
  const client = new MongoClient(uri);
  try {
    await client.connect();
    const db = client.db('opticell_db');
    const coll = db.collection('sensor_readings');
    const total = await coll.countDocuments();
    const latest = await coll.find().sort({ timestamp: -1 }).limit(1).toArray();
    const earliest = await coll.find().sort({ timestamp: 1 }).limit(1).toArray();
    const sensorCounts = await coll.aggregate([
      { $group: { _id: '$sensorId', count: { $sum: 1 } } },
      { $sort: { count: -1 } }
    ]).toArray();
    const recent24h = await coll.countDocuments({
      timestamp: { $gte: new Date(Date.now() - 1000 * 60 * 60 * 24) }
    });
    const recent1h = await coll.countDocuments({
      timestamp: { $gte: new Date(Date.now() - 1000 * 60 * 60) }
    });
    const recent10m = await coll.countDocuments({
      timestamp: { $gte: new Date(Date.now() - 1000 * 60 * 10) }
    });
    console.log(JSON.stringify({
      total,
      latest: latest[0] || null,
      earliest: earliest[0] || null,
      sensorCounts,
      recent24h,
      recent1h,
      recent10m,
    }, null, 2));
  } catch (err) {
    console.error(err);
    process.exit(1);
  } finally {
    await client.close();
  }
}

analyzeMetrics();
