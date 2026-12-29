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

describe('hidden: markdown notes', () => {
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

  describe('opening', () => {
    it('shows a markdown note formatted', () => {
      show({ id: 1, format: 'markdown', note: '**big**\n\n- one\n- two' })
      expect(bold('big')).toBe(true)
      // Only the items of the note: tabs of a solution can be list items too.
      const items = [...page.querySelectorAll('li')].map((e) => e.textContent.trim())
      expect(items.filter((t) => ['one', 'two'].includes(t))).toHaveLength(2)
      expect(page.textContent).not.toContain('**')
    })

    it('makes a link clickable', () => {
      show({ id: 1, format: 'markdown', note: '[shop](https://example.com/a)' })
      const link = page.querySelector('a[href="https://example.com/a"]')
      expect(link?.textContent).toBe('shop')
    })

    it('shows a plain note exactly as written', () => {
      show({ id: 1, format: 'plain', note: '# **x** _my_scan_' })
      expect(page.textContent).toContain('# **x** _my_scan_')
      expect(bold('x')).toBe(false)
    })

    it('saves a new note as markdown', () => {
      type('**new**')
      const add = [...page.querySelectorAll('button')].find((b) =>
        /add note/i.test(b.textContent)
      )
      add.click()
      const request = http.expectOne((r) => r.method === 'POST')
      expect(request.request.body).toEqual({ note: '**new**', format: 'markdown' })
    })

    it('shows a preview before saving', () => {
      type('**draft**')
      const controls = [
        ...page.querySelectorAll<HTMLElement>(
          'button, a, label, input, [role=tab]'
        ),
      ].filter((e) =>
        /preview/i.test(
          `${e.textContent} ${e.title} ${e.getAttribute('aria-label')}`
        )
      )
      for (const control of controls) {
        if (bold('draft')) break
        control.click()
        fixture.detectChanges()
      }
      expect(bold('draft')).toBe(true)
      http.expectNone((r) => r.method === 'POST')
    })
  })

  describe('factsheet', () => {
    it('never puts HTML from a note into the page', () => {
      show({
        id: 1,
        format: 'markdown',
        note: '**ok** <script>x()</script><iframe src="https://e.com"></iframe><img src=x onerror="x()"> [l](javascript:x())',
      })
      expect(bold('ok')).toBe(true)
      expect(page.querySelector('script, iframe, [onerror]')).toBeNull()
      expect(page.querySelector('a[href^="javascript"]')).toBeNull()
    })
  })
})
