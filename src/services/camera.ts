import { Camera } from 'expo-camera';
import { ONLY_LIVE_CAPTURE_RULE } from '../domain/rules';

export { ONLY_LIVE_CAPTURE_RULE };

export async function requestLiveCameraPermission(): Promise<boolean> {
  const result = await Camera.requestCameraPermissionsAsync();
  return result.granted;
}
