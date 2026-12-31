import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'park-courses',
	title: "Percursos de parques: pontos de controle, temporadas, meses e classificações",
	summary: "Como um percurso de parque cronometra sua corrida, por que cada ponto de controle conta, quando começam a temporada e o mês e como as classificações Mais rápidos e Mais conclusões ordenam corredores.",
	sections: [
		{
			heading: "O que é um percurso de parque",
			blocks: [
				{ type: 'p', text: "Um percurso de parque é um percurso fixo de contrarrelógio em uma trilha de um parque estadual ou nacional. Não há organizador nem dia de prova: corra sempre que o parque estiver aberto, e uma corrida que cobre o percurso inteiro é cronometrada. Encontre-os em **Corra quando quiser**, em [[route:/races|Provas e percursos]], com os mais próximos primeiro quando você define um lugar, ou veja todos em [[route:/parks|Percursos de parques]]. Para vê-los em um mapa ao lado de rotas e corridas, selecione **Mapa** ao lado de Corra quando quiser: isso abre [[route:/explore|Explorar]] com os percursos de parque e as corridas visíveis. Selecione **Percursos** no topo de Provas e percursos para listar só os percursos, um a um, sem o calendário de provas. Selecione **Filtros** para filtrar por extensão, piso (estrada, trilha ou misto) e formato, ou para ocultar os percursos fechados." },
				{
					type: 'list',
					items: [
						"É um contrarrelógio, não uma corrida. A trilha continua aberta a todos e ninguém faz o controle, então siga as regras do parque e dê passagem às outras pessoas na trilha.",
						"Cada página de percurso mostra a distância, o ganho de elevação, o formato, o piso e a dificuldade, de onde veio a linha do percurso e se ele está aberto.",
						"No celular, selecione **Correr este percurso** para abrir o gravador com o percurso carregado e toque em Iniciar quando estiver na linha de largada. Na web, **Ver a rota** abre o percurso como uma rota. Nenhuma das opções aparece enquanto o percurso estiver fechado.",
						"Em **Como chegar**, na página do percurso, você vê onde estacionar, quando o percurso tem uma nota sobre isso, e as coordenadas da largada e da chegada para copiar. Quando a largada fica a uma curta caminhada de onde você chega, também diz quanto caminhar, e o mapa desenha essa caminhada com uma linha tracejada. Selecione **Como chegar ao estacionamento** (ou **Como chegar à trilha**, quando não há estacionamento conhecido) para ver o caminho até onde a caminhada começa, ou **Como chegar à largada** quando o percurso começa onde você chega.",
						"O **Guia do percurso** na página do percurso mostra a largada, o sentido da corrida e as principais conversões na ordem, com o nome da trilha. Selecione **Mostrar todas as etapas** para ver cada etapa, com as pontes, vaus, estradas a atravessar, mudanças de piso e subidas. Ele é feito a partir de dados do mapa; enquanto ninguém o conferir no parque, isso aparece acima da lista. O mesmo guia vai no arquivo GPX do percurso.",
						"No celular, os parques e percursos que você abriu ficam salvos no aparelho, então a página de um percurso e **Correr este percurso** abrem mesmo em um parque sem sinal. A página então mostra quando a cópia foi salva; selecione **Atualizar** quando tiver sinal de novo para carregar o mais recente.",
					],
				},
				{ type: 'note', tone: 'caution', text: "Um percurso fechado não recebe tempos novos: uma corrida nele enquanto está fechado não é cronometrada, e os tempos que ele já tem continuam nas classificações. Não corra nele até que reabra. A página mostra quando o status foi verificado pela última vez." },
			],
		},
		{
			heading: "Pontos de controle: por que atalhos nunca contam",
			blocks: [
				{ type: 'p', text: "Além da largada e da chegada, um percurso pode ter pontos de controle pelo caminho. A sua corrida só é cronometrada se passar por todos os pontos de controle, na ordem, entre a largada e a chegada. Uma corrida que corta uma curva, pula um zigue-zague ou atravessa pelo meio perde um ponto de controle e não ganha tempo." },
				{ type: 'p', text: "Fique na trilha sinalizada. Cortar caminho danifica a trilha, e os parques tratam isso como uma infração das suas regras." },
			],
		},
		{
			heading: "As temporadas seguem o relógio do parque",
			blocks: [
				{ type: 'p', text: "Uma temporada é um ano civil no fuso horário do parque, não no seu. As classificações recomeçam à meia-noite de 1º de janeiro onde o parque fica." },
				{ type: 'p', text: "Por exemplo, uma corrida que começa às 22:00 de 31 de dezembro em um parque da Virgínia conta para aquele ano, mesmo que o seu celular esteja em um fuso onde já é 1º de janeiro." },
			],
		},
		{
			heading: "A classificação Mais rápidos",
			blocks: [
				{
					type: 'list',
					items: [
						"**Mais rápidos** ordena cada corredor pelo seu melhor tempo no percurso. Você aparece uma vez, com a sua melhor corrida.",
						"Por padrão ela mostra este ano. Selecione **Este mês** para ver o mês até agora, ou **Todos os tempos** para ver os melhores tempos de todos os tempos.",
						"Filtre por gênero ou faixa etária. O filtro de idade só inclui quem deu consentimento de dados de saúde, então a classificação filtrada pode ser menor que a classificação completa.",
					],
				},
			],
		},
		{
			heading: "A classificação Mais conclusões",
			blocks: [
				{ type: 'p', text: "**Mais conclusões** premia quem volta sempre. Ela conta os dias em que você concluiu o percurso, no fuso horário do parque, então várias voltas no mesmo dia contam como uma." },
			],
		},
		{
			heading: "Meses: uma classificação nova todo mês",
			blocks: [
				{ type: 'p', text: "As duas classificações também funcionam mês a mês. Um mês é um mês do calendário no fuso horário do parque, da meia-noite do dia 1 à meia-noite do dia 1 do mês seguinte, então uma corrida às 23:30 de 31 de outubro no horário do parque conta para outubro." },
				{
					type: 'list',
					items: [
						"Selecione **Este mês** para ver o mês até agora, e use as setas ao lado do nome do mês para voltar a meses anteriores.",
						"Cada percurso na página de um parque mostra quantas pessoas o correram este mês.",
						"Um tempo em um percurso de parque, na página da sua corrida, mostra a posição naquele mês e naquele ano, por exemplo N.º 2 em novembro, n.º 9 em 2026. O adesivo **Percurso de parque** de uma imagem compartilhada mostra a posição do mês, e também a do ano quando ela está entre as 10 primeiras.",
						"Quando um mês termina no horário do parque, você recebe na caixa de entrada um aviso com seu melhor tempo daquele mês em cada percurso que correu. Desative com **Meses nos percursos de parque**: na web, em [[route:/settings/notifications|Notificações]]; no app do celular, em **Notificações** na aba **Você**.",
						"As medalhas de meses de parque contam os meses em que você concluiu um percurso de parque, aos 3, 6, 12 e 24 meses. Contam conclusões, nunca posições.",
					],
				},
			],
		},
		{
			heading: "Quem aparece nas classificações",
			blocks: [
				{
					type: 'list',
					items: [
						"Você precisa estar conectado para ver as classificações. Sem entrar na conta, a página do percurso ainda mostra o percurso e um link **Entrar**.",
						"O tempo de uma corrida que outras pessoas não podem ver não é mostrado a elas.",
						"Você não vê as pessoas que bloqueou, e elas não veem você.",
					],
				},
				{ type: 'note', tone: 'caution', text: "Uma corrida é comparada com os percursos de parque nos nossos servidores logo depois de ser salva ou importada, de qualquer dispositivo. Um novo tempo pode levar alguns minutos para aparecer em uma classificação." },
			],
		},
		{
			heading: "Corridas em grupo em um percurso",
			blocks: [
				{ type: 'p', text: "Um clube pode fazer sua corrida em grupo em um percurso de parque, e quem publica uma corrida em grupo também pode. Ao criar ou editar uma corrida em grupo ou um evento de ciclismo, use **Acontece em um percurso de parque** para encontrar um percurso aberto pelo nome dele ou do parque, e escolha-o. O percurso fica vinculado ao evento, não é copiado para ele: deixe Distância em branco e o evento mostra o comprimento do percurso." },
				{
					type: 'list',
					items: [
						"Ao escolher um percurso, você vê também as regras do parque: correr em grupo ou fazer um evento em um parque pode exigir uma autorização do parque, então consulte o parque antes de ir.",
						"Só é possível escolher um percurso aberto. Se ele fechar depois, o evento mantém o vínculo e avisa que o percurso está fechado, ou quando termina um fechamento sazonal.",
						"A página do evento mostra o percurso e abre a página dele. **Tempos no percurso nesta corrida** lista os tempos que as pessoas que vão à corrida fizeram no percurso, de 30 minutos antes da largada até 2 horas depois. São tempos, não colocações de prova, e você só vê os tempos das corridas que tem permissão para ver.",
						"Em uma corrida semanal, a lista mantém os tempos da última corrida por um dia e depois passa para a semana seguinte.",
						"A página de um percurso lista as próximas cinco corridas em grupo nele em **Corridas em grupo neste percurso**, e a página de um parque lista as do parque em **Corridas em grupo neste parque**. Quando há mais de cinco, um botão abaixo da lista mostra as próximas.",
						"Para trocar o percurso depois, edite o evento, ou selecione **Remover percurso** para tirá-lo. Quem organiza encontra **Editar evento** no menu **Ações do evento**, no topo do evento, na web, e na tela do evento no celular.",
					],
				},
			],
		},
	],
	sources: {
		title: "80ff9e4c22672c3e",
		summary: "a8d0d3cdf47ef5c6",
		"s0.heading": "216fc084817bfda9",
		"s0.b0": "948ba3f995a9f25f",
		"s0.b1.i0": "a8567bc2512800d1",
		"s0.b1.i1": "420575263613791d",
		"s0.b1.i2": "cdd14254d41b3936",
		"s0.b1.i3": "06067d4da64a322e",
		"s0.b1.i4": "c6f67a9d44f77cb6",
		"s0.b1.i5": "8d618d5860d1883c",
		"s0.b2": "a9aa6fec9968fc90",
		"s1.heading": "0026d1ddae689c8a",
		"s1.b0": "f00cd3cca5bfc92f",
		"s1.b1": "36e6dc7fd586b7d7",
		"s2.heading": "5ba4de4e9cb351a4",
		"s2.b0": "f5cb979a283038fa",
		"s2.b1": "6afb246fc0e80841",
		"s3.heading": "f90c634a3c69c00f",
		"s3.b0.i0": "8bab47facf52e4fd",
		"s3.b0.i1": "01322b98d3fa4762",
		"s3.b0.i2": "b2bbf4b61f684baf",
		"s4.heading": "d62c88ea85d104ce",
		"s4.b0": "23512913978ca5c1",
		"s5.heading": "2158104d68549d3e",
		"s5.b0": "f8cebd1b6b6f6d5c",
		"s5.b1.i0": "95832d49c27d961e",
		"s5.b1.i1": "e5fd55e453a25d9a",
		"s5.b1.i2": "0220ee50a2c3ffc2",
		"s5.b1.i3": "3c988cac91d6d886",
		"s5.b1.i4": "9f0fedf00dcae221",
		"s6.heading": "b119ed9eec93efe3",
		"s6.b0.i0": "bee88a50dcbbbfa2",
		"s6.b0.i1": "25229437ce8179b8",
		"s6.b0.i2": "c95241619d2e3582",
		"s6.b1": "f0b47eeb5f542fe4",
		"s7.heading": "ca2114b702b37595",
		"s7.b0": "ac39ab249e465be7",
		"s7.b1.i0": "94e5f1344e425f79",
		"s7.b1.i1": "d8d448d6b0029205",
		"s7.b1.i2": "ffe0c2cbcc6240ad",
		"s7.b1.i3": "d9ebdfe0790f24f8",
		"s7.b1.i4": "960dc887efdc98d4",
		"s7.b1.i5": "c2e8cbad9e10d6ca",
	},
};
