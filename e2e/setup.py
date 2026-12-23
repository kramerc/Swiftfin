"""Completes the setup of a new Jellyfin server and adds the tuner and users of the test."""
import json, sys, time, urllib.request

BASE, TUNER = sys.argv[1], sys.argv[2]
AUTH = 'MediaBrowser Client="e2e", Device="e2e", DeviceId="e2e", Version="1"'


def call(method, path, body=None):
    request = urllib.request.Request(BASE + path, method=method, data=None if body is None else json.dumps(body).encode(),
                                     headers={'Authorization': AUTH, 'Content-Type': 'application/json'})
    with urllib.request.urlopen(request, timeout=60) as response:
        data = response.read()
        return json.loads(data) if data else None


for _ in range(90):
    try:
        call('GET', '/Startup/User')
        break
    except OSError:
        time.sleep(1)
call('POST', '/Startup/Configuration', {'UICulture': 'en-US', 'MetadataCountryCode': 'US', 'PreferredMetadataLanguage': 'en'})
call('POST', '/Startup/User', {'Name': 'root', 'Password': 'e2e-only'})
call('POST', '/Startup/Complete')
AUTH += f''', Token="{call('POST', '/Users/AuthenticateByName', {'Username': 'root', 'Pw': 'e2e-only'})['AccessToken']}"'''

for name, mode in (('always', 'Always'), ('none', 'None')):
    user = call('POST', '/Users/New', {'Name': name})
    call('POST', f"/Users/Configuration?userId={user['Id']}",
         {**user['Configuration'], 'SubtitleMode': mode, 'SubtitleLanguagePreference': 'eng'})
call('POST', '/LiveTv/TunerHosts', {'Type': 'm3u', 'Url': TUNER, 'FriendlyName': 'e2e', 'TunerCount': 4})
for _ in range(60):
    channels = call('GET', '/LiveTv/Channels')['Items']
    if channels:
        break
    time.sleep(1)
print([channel['Name'] for channel in channels])
info = call('POST', f"/Items/{channels[0]['Id']}/PlaybackInfo?autoOpenLiveStream=true", {'DeviceProfile': {
    'DirectPlayProfiles': [{'Type': 'Video', 'Container': 'ts,mpegts', 'VideoCodec': 'mpeg2video', 'AudioCodec': 'ac3'}]}})
source = info['MediaSources'][0]
print({key: source.get(key) for key in ('SupportsDirectPlay', 'Container', 'DefaultSubtitleStreamIndex', 'TranscodingUrl')},
      [(s['Type'], s.get('Codec'), s['Index']) for s in source['MediaStreams']])
call('POST', f"/LiveStreams/Close?liveStreamId={source['LiveStreamId']}")
