export class ComputerKey {
  label:string;
  code:number;
  weight:number;
  modifier:string;
  accessibilityLabel:string;
  constructor(label:string,code:number,weight:number=1,modifier:string='',accessibilityLabel:string=label){
    this.label=label;this.code=code;this.weight=weight;this.modifier=modifier;this.accessibilityLabel=accessibilityLabel;
  }
}

export const MODIFIER_KEYS:ComputerKey[]=[
  new ComputerKey('Ctrl',162,1,'Ctrl'),new ComputerKey('Shift',160,1,'Shift'),
  new ComputerKey('Alt',164,1,'Alt'),new ComputerKey('Win',91,1,'Win')
];

export const COMPUTER_ROWS:ComputerKey[][]=[
  [new ComputerKey('− _',189,1,'','减号和下划线'),new ComputerKey('= +',187,1,'','等号和加号'),
    new ComputerKey('[ {',219,1,'','左方括号和左花括号'),new ComputerKey('] }',221,1,'','右方括号和右花括号'),
    new ComputerKey('\\ |',220,1,'','反斜线和竖线'),new ComputerKey('; :',186,1,'','分号和冒号'),
    new ComputerKey("' \"",222,1,'','单引号和双引号'),new ComputerKey(', <',188,1,'','逗号和小于号'),
    new ComputerKey('. >',190,1,'','句点和大于号'),new ComputerKey('/ ?',191,1,'','斜线和问号')],
  [new ComputerKey('1',49),new ComputerKey('2',50),new ComputerKey('3',51),new ComputerKey('4',52),new ComputerKey('5',53),
    new ComputerKey('6',54),new ComputerKey('7',55),new ComputerKey('8',56),new ComputerKey('9',57),new ComputerKey('0',48)],
  [new ComputerKey('Q',81),new ComputerKey('W',87),new ComputerKey('E',69),new ComputerKey('R',82),new ComputerKey('T',84),
    new ComputerKey('Y',89),new ComputerKey('U',85),new ComputerKey('I',73),new ComputerKey('O',79),new ComputerKey('P',80)],
  [new ComputerKey('A',65),new ComputerKey('S',83),new ComputerKey('D',68),new ComputerKey('F',70),new ComputerKey('G',71),
    new ComputerKey('H',72),new ComputerKey('J',74),new ComputerKey('K',75),new ComputerKey('L',76),new ComputerKey('⌫',8,1,'','退格')],
  [new ComputerKey('Z',90),new ComputerKey('X',88),new ComputerKey('C',67),new ComputerKey('V',86),new ComputerKey('B',66),
    new ComputerKey('N',78),new ComputerKey('M',77),new ComputerKey('空格',32,1.5),new ComputerKey('Enter',13,1.5,'','回车')]
];

export const FUNCTION_ROWS:ComputerKey[][]=[
  [new ComputerKey('Esc',27),new ComputerKey('Tab',9),new ComputerKey('` ~',192,1,'','反引号和波浪号'),
    new ComputerKey('PrtSc',44),new ComputerKey('ScrLk',145),new ComputerKey('Pause',19)],
  [new ComputerKey('F1',112),new ComputerKey('F2',113),new ComputerKey('F3',114),
    new ComputerKey('Ins',45),new ComputerKey('Home',36),new ComputerKey('PgUp',33)],
  [new ComputerKey('F4',115),new ComputerKey('F5',116),new ComputerKey('F6',117),
    new ComputerKey('Del',46),new ComputerKey('End',35),new ComputerKey('PgDn',34)],
  [new ComputerKey('F7',118),new ComputerKey('F8',119),new ComputerKey('F9',120),
    new ComputerKey('Caps',20),new ComputerKey('↑',38,1,'','向上'),new ComputerKey('菜单',93,1,'','菜单键')],
  [new ComputerKey('F10',121),new ComputerKey('F11',122),new ComputerKey('F12',123),
    new ComputerKey('←',37,1,'','向左'),new ComputerKey('↓',40,1,'','向下'),new ComputerKey('→',39,1,'','向右')]
];

export const NUMBER_ROWS:ComputerKey[][]=[
  [new ComputerKey('Num',144),new ComputerKey('/',111),new ComputerKey('×',106),new ComputerKey('−',109)],
  [new ComputerKey('7',103),new ComputerKey('8',104),new ComputerKey('9',105),new ComputerKey('+',107)],
  [new ComputerKey('4',100),new ComputerKey('5',101),new ComputerKey('6',102),new ComputerKey('⌫',8)],
  [new ComputerKey('1',97),new ComputerKey('2',98),new ComputerKey('3',99),new ComputerKey('Enter',13)],
  [new ComputerKey('0',96,2),new ComputerKey('.',110),new ComputerKey('Del',46)]
];

// Six desktop rows. Reuse the original VK definitions and modifier dispatch.
export const FULL_ROWS:ComputerKey[][]=[
  [new ComputerKey('Esc',27,1.5),...FUNCTION_ROWS[1].slice(0,3),...FUNCTION_ROWS[2].slice(0,3),
    ...FUNCTION_ROWS[3].slice(0,3),...FUNCTION_ROWS[4].slice(0,3)],
  [new ComputerKey('`',192),...COMPUTER_ROWS[1],new ComputerKey('-',189),new ComputerKey('=',187),
    new ComputerKey('⌫',8,2,'','退格')],
  [new ComputerKey('Tab',9,1.5),...COMPUTER_ROWS[2],new ComputerKey('[',219),new ComputerKey(']',221),
    new ComputerKey('\\',220,1.5)],
  [new ComputerKey('Caps',20,1.8),...COMPUTER_ROWS[3].slice(0,9),new ComputerKey(';',186),
    new ComputerKey("'",222),new ComputerKey('Enter',13,2.2)],
  [new ComputerKey('Shift',160,2.3,'Shift'),...COMPUTER_ROWS[4].slice(0,7),new ComputerKey(',',188),
    new ComputerKey('.',190),new ComputerKey('/',191),new ComputerKey('Shift',160,2.7,'Shift')],
  [new ComputerKey('Ctrl',162,1.4,'Ctrl'),new ComputerKey('Win',91,1.3,'Win'),new ComputerKey('Alt',164,1.3,'Alt'),
    new ComputerKey('Space',32,5.6,'','空格'),new ComputerKey('Alt',164,1.3,'Alt'),
    new ComputerKey('Win',91,1.3,'Win'),new ComputerKey('菜单',93,1.4),new ComputerKey('Ctrl',162,1.4,'Ctrl')]
];

export const CONTROL_ROWS:ComputerKey[][]=[
  FUNCTION_ROWS[0].slice(3),FUNCTION_ROWS[1].slice(3),FUNCTION_ROWS[2].slice(3),
  [new ComputerKey('↑',38,1,'','向上')],FUNCTION_ROWS[4].slice(3)
];
