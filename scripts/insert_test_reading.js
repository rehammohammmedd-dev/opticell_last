/* Insert a test sensor reading into the configured MongoDB.
   Usage: node scripts/insert_test_reading.js
   Requires MONGODB_URI in environment. Optionally set MONGODB_DB.
*/
const { MongoClient } = require('mongodb');

async function main(){
  const uri = process.env.MONGODB_URI;
  const dbName = process.env.MONGODB_DB || 'opticell_db';
  const collectionName = process.env.SENSOR_COLLECTION || 'sensor_readings';

  if (!uri) {
    console.error('MONGODB_URI not set in environment. Aborting.');
    process.exit(2);
  }

  const client = new MongoClient(uri, { maxPoolSize: 5 });
  await client.connect();
  const db = client.db(dbName);
  const coll = db.collection(collectionName);

  const now = new Date();
  const testDoc = {
    sensorId: 999,
    data: {
      temprature: 55.5,
      humidity: 42.1,
      pressure: 101.3,
      gas_quality: 12
    },
    timestamp: now.toISOString(),
    createdAt: now.toISOString(),
    test: true
  };

  const r = await coll.insertOne(testDoc);
  console.log('Inserted test doc with _id=', r.insertedId.toString());
  await client.close();
}

main().catch(err => {
  console.error(err);
  process.exit(1);
});
