// ⚠️  DEBUG SCRIPT - DO NOT COMMIT TO PRODUCTION
// This script contains hardcoded MongoDB credentials for development debugging only.
// Add to .gitignore before production deployment.
// For production diagnostics, use env vars via process.env.MONGODB_URI

const { MongoClient } = require('mongodb');

const uri = 'mongodb://amohamed0238_db_user:127124t1123128312@ac-hdayv07-shard-00-00.cwxvi7c.mongodb.net:27017,ac-hdayv07-shard-00-01.cwxvi7c.mongodb.net:27017,ac-hdayv07-shard-00-02.cwxvi7c.mongodb.net:27017/opticell_db?ssl=true&replicaSet=atlas-bryk1f-shard-0&authSource=admin&retryWrites=true&w=majority&appName=opticell';

async function inspect() {
  const client = new MongoClient(uri);
  try {
    await client.connect();
    const admin = client.db().admin();
    const dbs = await admin.listDatabases();
    const result = [];
    for (const dbInfo of dbs.databases) {
      const dbName = dbInfo.name;
      if (['admin', 'local', 'config'].includes(dbName)) continue;
      const db = client.db(dbName);
      const collInfos = await db.listCollections().toArray();
      const collDetails = [];
      for (const collInfo of collInfos) {
        const collName = collInfo.name;
        const coll = db.collection(collName);
        const stats = await db.command({ collStats: collName });
        const sample = await coll.find({}).limit(5).toArray();
        collDetails.push({
          name: collName,
          stats: {
            count: stats.count,
            size: stats.size,
            storageSize: stats.storageSize,
            totalIndexSize: stats.totalIndexSize,
            avgObjSize: stats.avgObjSize,
            nindexes: stats.nindexes,
          },
          sample,
        });
      }
      result.push({ name: dbName, collections: collDetails });
    }
    console.log(JSON.stringify(result, null, 2));
  } catch (err) {
    console.error(err);
    process.exit(1);
  } finally {
    await client.close();
  }
}

inspect();
