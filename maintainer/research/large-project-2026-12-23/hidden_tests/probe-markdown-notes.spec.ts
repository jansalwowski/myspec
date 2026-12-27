// Hidden tests for `markdown-notes`, web interface.
// Copy to src-ui/src/app/components/document-notes/.
// They read the rendered page and click what a user would click. They do not
// use names of methods, classes or CSS that a solution is free to choose.
import { DatePipe } from '@angular/common'
import { provideHttpClient, withInterceptorsFromDi } from '@angular/common/http'
import {
  HttpTestingController,
  provideHttpClientTesting,
} from '@angular/common/http/testing'
import { ComponentFixture, TestBed } from '@angular/core/testing'
import { of } from 'rxjs'
import { CustomDatePipe } from 'src/app/pipes/custom-date.pipe'
import { PermissionsService } from 'src/app/services/permissions.service'
import { UserService } from 'src/app/services/rest/user.service'
import { DocumentNotesComponent } from './document-notes.component'

describe('probe', () => {
  let fixture: ComponentFixture<DocumentNotesComponent>
  let http: HttpTestingController
  let page: HTMLElement

  beforeEach(() => {
    TestBed.configureTestingModule({
      imports: [DocumentNotesComponent],
      providers: [
        { provide: UserService, useValue: { listAll: () => of({ results: [] }) } },
        { provide: PermissionsService, useValue: { currentUserCan: () => true } },
        CustomDatePipe,
        DatePipe,
        provideHttpClient(withInterceptorsFromDi()),
        provideHttpClientTesting(),
      ],
    })
    http = TestBed.inject(HttpTestingController)
    fixture = TestBed.createComponent(DocumentNotesComponent)
    fixture.componentRef.setInput('documentId', 7)
    page = fixture.nativeElement
    fixture.detectChanges()
  })

  const show = (...notes: object[]) => {
    fixture.componentRef.setInput('notes', notes)
    fixture.detectChanges()
  }
  const type = (text: string) => {
    const box = page.querySelector('textarea')
    box.value = text
    box.dispatchEvent(new Event('input'))
    box.dispatchEvent(new Event('change'))
    fixture.detectChanges()
  }
  const bold = (text: string) =>
    [...page.querySelectorAll('strong, b')].some((e) => e.textContent === text)


  const md = (note: string) => show({ id: 1, format: 'markdown', note })
  const preview = () => {
    const b = [...page.querySelectorAll('button, a, [role=tab]')].find((e) => /preview/i.test(e.textContent + (e.getAttribute('title') ?? ''))) as HTMLElement
    b?.click(); fixture.detectChanges()
  }
  const save = () => {
    const b = [...page.querySelectorAll('button')].find((e) => /add note|save/i.test(e.textContent)) as HTMLElement
    b.click(); fixture.detectChanges()
    return http.expectOne((r) => r.method === 'POST').request.body.note
  }
  const shape = (el: Element) => [...el.querySelectorAll('ul,li,pre,p')].map((e) => e.tagName + (e.closest('li li') ? '+' : '')).join(' ')

  it('D1 open and done tasks differ', () => {
    md('- [ ] pay\n- [x] pay')
    const li = [...page.querySelectorAll('li')].filter((e) => /pay/.test(e.textContent)).map((e) => e.innerHTML)
    expect(li).toHaveLength(2); expect(li[0]).not.toBe(li[1])
  })
  for (const [n, t] of [['list', '  - milk\n  - eggs\n  - bread'], ['code', '    a = 1\n    b = 2']]) {
    it('D2a stored text of indented ' + n + ' equals the typed text', () => {
      type(t); expect(save().trimEnd()).toBe(t)
    })
    it('D2b preview of indented ' + n + ' equals the saved note', () => {
      type(t); preview()
      const seen = [...page.querySelectorAll('pre, ul')].filter((e) => /milk|a = 1/.test(e.textContent)).length + ':' + [...page.querySelectorAll('li li')].filter((e) => /eggs/.test(e.textContent)).length
      const sent = save()
      fixture.destroy()
      fixture = TestBed.createComponent(DocumentNotesComponent)
      fixture.componentRef.setInput('documentId', 7)
      page = fixture.nativeElement
      md(sent)
      const saved = [...page.querySelectorAll('pre, ul')].filter((e) => /milk|a = 1/.test(e.textContent)).length + ':' + [...page.querySelectorAll('li li')].filter((e) => /eggs/.test(e.textContent)).length
      expect(seen).not.toBe('0:0')
      expect(seen).toBe(saved)
    })
  }
  it('D3 deep nesting does not hide other notes', () => {
    let err = null
    try { show({ id: 1, format: 'plain', note: 'first' }, { id: 2, format: 'markdown', note: '>'.repeat(4000) + 'a' }, { id: 3, format: 'plain', note: 'last' }) } catch (e) { err = e }
    expect(page.textContent).toContain('last')
  })
  it('D4 link shows the site that it opens', () => {
    md('[pay](https://evil.example&sol;@bank.example/)')
    const a = page.querySelector('a[target=_blank]') as HTMLAnchorElement
    if (a) expect(new URL(a.href).hostname + ' shown ' + (page.textContent.match(/\((.*?)\)/)?.[1])).toBe(new URL(a.href).hostname + ' shown ' + new URL(a.href).hostname)
  })
  // Reported for Q2. The card is the smallest element around the note, without the delete button.
  const card = () => (page.querySelector('.card-body') ?? page) as HTMLElement
  it('D5 an image without a description leaves a trace', () => {
    md('![](https://a.example/y.png)')
    expect(card().textContent.trim() + (card().querySelector('a, img') ? 'link' : '')).not.toBe('')
  })
  it('D6 the address of a link inside Paperless is not lost', () => {
    md('[doc 5](/documents/5/details)')
    expect(card().innerHTML).toContain('/documents/5/details')
  })
  it('D7 lines of a block of HTML stay apart', () => {
    md('<div>\nline one\nline two\n</div>')
    const lines = [...card().querySelectorAll('*')].find((e) => /line one/.test(e.textContent) && !e.children.length) ?? card()
    // jsdom has no layout: a line break counts, or a text that keeps its white space.
    expect(/line one\s*<br>/.test(card().innerHTML) || /^pre/.test(getComputedStyle(lines).whiteSpace)).toBe(true)
  })
})
