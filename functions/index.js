/**
 * Cloud Functions for Dispatch & Tracking App.
 * 
 * Handles event-driven notifications via FCM:
 * 1. New task assigned → notify driver
 * 2. Task rejected → notify admin
 * 3. Task reassigned → notify new driver
 * 4. Task status changed → notify admin
 * 5. Task completed → notify admin
 */

const { onDocumentCreated, onDocumentUpdated } = require("firebase-functions/v2/firestore");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");

initializeApp();

const db = getFirestore();
const messaging = getMessaging();

/**
 * Helper: Get FCM token for a user.
 */
async function getFcmToken(userId) {
  try {
    const tokenDoc = await db.collection("fcmTokens").doc(userId).get();
    if (tokenDoc.exists) {
      return tokenDoc.data().token;
    }
  } catch (error) {
    console.error(`Error getting FCM token for ${userId}:`, error);
  }
  return null;
}

/**
 * Helper: Send FCM notification.
 */
async function sendNotification(token, title, body, data = {}) {
  if (!token) {
    console.log("No FCM token available, skipping notification");
    return;
  }

  try {
    await messaging.send({
      token: token,
      notification: {
        title: title,
        body: body,
      },
      data: {
        ...data,
        click_action: "FLUTTER_NOTIFICATION_CLICK",
      },
      android: {
        priority: "high",
        notification: {
          sound: "default",
          channelId: "dispatch_tracking",
        },
      },
    });
    console.log(`Notification sent: ${title}`);
  } catch (error) {
    console.error("Error sending notification:", error);
    // If token is invalid, remove it from Firestore
    if (error.code === "messaging/registration-token-not-registered" ||
        error.code === "messaging/invalid-registration-token") {
      try {
        const tokenSnapshot = await db.collection("fcmTokens")
          .where("token", "==", token).get();
        const batch = db.batch();
        tokenSnapshot.forEach(doc => batch.delete(doc.ref));
        await batch.commit();
        console.log("Removed invalid FCM token from Firestore");
      } catch (cleanupError) {
        console.error("Error removing invalid token:", cleanupError);
      }
    }
  }
}

/**
 * Helper: Get user name by ID.
 */
async function getUserName(userId) {
  try {
    const userDoc = await db.collection("users").doc(userId).get();
    if (userDoc.exists) {
      return userDoc.data().name || "Pengguna";
    }
  } catch (error) {
    console.error(`Error getting user name for ${userId}:`, error);
  }
  return "Pengguna";
}

/**
 * 1. When a new task is created → notify assigned driver.
 */
exports.onTaskCreated = onDocumentCreated("tasks/{taskId}", async (event) => {
  const taskData = event.data.data();
  const taskId = event.params.taskId;

  if (!taskData || !taskData.assignedDriverId) return;

  const driverToken = await getFcmToken(taskData.assignedDriverId);
  await sendNotification(
    driverToken,
    "Tugas Baru",
    `Anda mendapat tugas ${taskData.taskType} dari ${taskData.pickupLocation} ke ${taskData.destinationLocation}`,
    { taskId: taskId, type: "NEW_TASK" }
  );
});

/**
 * 2. When task is updated — handle various scenarios.
 */
exports.onTaskUpdated = onDocumentUpdated("tasks/{taskId}", async (event) => {
  const before = event.data.before.data();
  const after = event.data.after.data();
  const taskId = event.params.taskId;

  if (!before || !after) return;

  // Scenario A: Task was rejected (rejectionReason changed)
  if (after.rejectionReason && after.rejectionReason !== before.rejectionReason) {
    const adminToken = await getFcmToken(after.adminId);
    const driverName = await getUserName(before.assignedDriverId);
    await sendNotification(
      adminToken,
      "Tugas Ditolak",
      `${driverName} menolak tugas: ${after.rejectionReason}`,
      { taskId: taskId, type: "TASK_REJECTED" }
    );
  }

  // Scenario B: Task was reassigned (assignedDriverId changed)
  if (after.assignedDriverId !== before.assignedDriverId) {
    const newDriverToken = await getFcmToken(after.assignedDriverId);
    await sendNotification(
      newDriverToken,
      "Tugas Baru Ditugaskan",
      `Anda mendapat tugas ${after.taskType} dari ${after.pickupLocation} ke ${after.destinationLocation}`,
      { taskId: taskId, type: "TASK_REASSIGNED" }
    );
  }

  // Scenario C: Status changed
  if (after.status !== before.status) {
    const adminToken = await getFcmToken(after.adminId);

    // Notify admin of status changes
    if (after.status === "ACCEPTED") {
      const driverName = await getUserName(after.assignedDriverId);
      await sendNotification(
        adminToken,
        "Tugas Diterima",
        `${driverName} menerima tugas ${after.taskType}`,
        { taskId: taskId, type: "TASK_ACCEPTED" }
      );
    } else if (after.status === "COMPLETED") {
      const driverName = await getUserName(after.assignedDriverId);
      await sendNotification(
        adminToken,
        "Tugas Selesai",
        `${driverName} menyelesaikan tugas ${after.taskType}`,
        { taskId: taskId, type: "TASK_COMPLETED" }
      );
    } else if (after.status !== before.status && after.status !== "PENDING") {
      await sendNotification(
        adminToken,
        "Status Tugas Berubah",
        `Tugas ${after.taskType}: ${before.status} → ${after.status}`,
        { taskId: taskId, type: "STATUS_UPDATED" }
      );
    }
  }
});

/**
 * 3. Callable function to create a new driver account securely.
 * This prevents the Admin's client session from swapping to the newly created user.
 */
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { getAuth } = require("firebase-admin/auth");

exports.createDriverAccount = onCall(async (request) => {
  // 1. Verify Authentication & Authorization
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "User must be authenticated.");
  }

  const callerId = request.auth.uid;
  const callerDoc = await db.collection("users").doc(callerId).get();

  if (!callerDoc.exists || callerDoc.data().role !== "ADMIN") {
    throw new HttpsError("permission-denied", "Only ADMIN can create driver accounts.");
  }

  const { email, password, name, phone, vehicleType, licensePlate } = request.data;

  if (!email || !password || !name || !phone || !vehicleType || !licensePlate) {
    throw new HttpsError("invalid-argument", "Missing required fields.");
  }

  // Validate email format
  const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
  if (!emailRegex.test(email)) {
    throw new HttpsError("invalid-argument", "Invalid email format.");
  }

  // Validate password length
  if (password.length < 6) {
    throw new HttpsError("invalid-argument", "Password must be at least 6 characters.");
  }

  let newUserId = null;

  try {
    // 2. Create user in Firebase Auth
    const userRecord = await getAuth().createUser({
      email: email,
      password: password,
      displayName: name,
    });

    newUserId = userRecord.uid;
    const now = new Date();

    // 3. Create Firestore profiles in a batch
    const batch = db.batch();

    const userRef = db.collection("users").doc(newUserId);
    batch.set(userRef, {
      id: newUserId,
      email: email,
      name: name,
      phone: phone,
      role: "DRIVER",
      createdAt: now,
      updatedAt: now,
    });

    const driverRef = db.collection("drivers").doc(newUserId);
    batch.set(driverRef, {
      id: newUserId,
      vehicleType: vehicleType,
      licensePlate: licensePlate,
      isOnline: false,
      createdAt: now,
      updatedAt: now,
      name: name,
      phone: phone,
    });

    await batch.commit();

    return {
      success: true,
      driverId: newUserId,
      message: "Driver account created successfully.",
    };
  } catch (error) {
    console.error("Error creating driver account:", error);

    // Compensation: if Auth user was created but Firestore batch failed,
    // delete the orphaned Auth user to prevent inconsistent state.
    if (newUserId) {
      try {
        await getAuth().deleteUser(newUserId);
        console.log(`Compensated: deleted orphaned Auth user ${newUserId}`);
      } catch (cleanupError) {
        console.error(`Failed to cleanup orphaned Auth user ${newUserId}:`, cleanupError);
      }
    }

    if (error.code === "auth/email-already-exists") {
      throw new HttpsError("already-exists", "Email sudah terdaftar.");
    }

    throw new HttpsError("internal", error.message || "Failed to create driver.");
  }
});
