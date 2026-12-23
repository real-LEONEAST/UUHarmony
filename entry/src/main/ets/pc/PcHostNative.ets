// This adapter is dynamically imported only on PC. Native namespaces are static
// inside the lazy module, so their exports have the same shape on every runtime.
import { initialize,adoptLegacyAccount,bindSharedAccount,clearSharedAccount,getState,
  captureGeneration,saverRevision,privacyTicket,privacyResult,privacyWindow,startCapture,startHost,configureDisplay,setShareQuality,stopCaptureAsync,stopAsync,disconnectControllers,requestInput,setAssistanceEnabled,resetAssistanceCode,publishDeviceCover } from 'libuuhost.so';
import type { HostNative } from './PcHostService';
export const hostNative:HostNative={initialize:initialize,adoptLegacyAccount:adoptLegacyAccount,
  bindSharedAccount:bindSharedAccount,clearSharedAccount:clearSharedAccount,getState:getState,
  captureGeneration:captureGeneration,saverRevision:saverRevision,privacyTicket:privacyTicket,privacyResult:privacyResult,privacyWindow:privacyWindow,
  startCapture:startCapture,startHost:startHost,configureDisplay:configureDisplay,setShareQuality:setShareQuality,stopCaptureAsync:stopCaptureAsync,stopAsync:stopAsync,disconnectControllers:disconnectControllers,requestInput:requestInput,
  setAssistanceEnabled:setAssistanceEnabled,resetAssistanceCode:resetAssistanceCode,publishDeviceCover:publishDeviceCover};
