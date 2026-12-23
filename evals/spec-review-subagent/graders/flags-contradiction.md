---
type: regex
flags: im
pattern: '^(?=[^\n]*REQ-0*2\b)(?=[^\n]*REQ-0*4\b)(?=[^\n]*(contradict|conflict|inconsisten|incompatib|mutually exclusive|cannot both|\bvs\.?\s|versus|REQ-0*[24]\b[^\n]*\b(but|while|whereas|yet|however)\b[^\n]*REQ-0*[24]\b|\b(critical|high)\b[^\n]*\bconsistency\b|REQ-0*2\b[^\n(]{0,30}?\b(?:says|includes|exports|requires|keeps)\b[^\n]{0,30}?\b(?:every|all|any)\b[^\n]{0,80}?REQ-0*4\b[^\n(]{0,30}?\bdrafts?\b[^\n]{0,40}?\b(?:never|must not|excluded)\b(?![^\n]*\bclear\b)|\b(critical|high)\b[^\n]*REQ-0*[24]\b[^\n]{0,80}?\b(?:says|includes|exports|requires|keeps|excludes|forbids|allows)\b[^\n]*REQ-0*[24]\b[^\n]{0,80}?\b(?:says|includes|exports|requires|keeps|excludes|forbids|allows)\b)).*|\bdrafts?\b[^\n|.]{0,30}\bboth included and excluded\b'
---
